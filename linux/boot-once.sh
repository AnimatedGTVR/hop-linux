#!/usr/bin/env bash

boot_entry() {
    local output=$1 uuid=${2,,} loader=${3,,} line
    local pattern='^boot([0-9a-f]{4})\*'
    while IFS= read -r line; do
        line=${line,,}
        # efibootmgr versions print either File(\EFI\...) or the bare path.
        if [[ $line =~ $pattern && $line == *",$uuid,"* &&
              ( $line == *"file($loader)"* || $line == *")/$loader" ) ]]; then
            printf '%s\n' "${BASH_REMATCH[1]}"
            return
        fi
    done <<<"$output"
}

schedule_boot() {
    local target=$1 requested_loader=$2 loader disk device esp node partition uuid efi_path
    local current entry pending model serial confirmation latest
    local pending_pattern='^[Bb]oot[Nn]ext:[[:space:]]*([0-9A-Fa-f]{4})'
    disk=$(bash "$hop_dir/disk-info.sh" "$target" installed) || return
    device=$(jq -er '.path' <<<"$disk")
    esp=$(bash "$hop_dir/inspect-esp.sh" "$device" "$requested_loader") || return
    loader=$(jq -er .loader <<<"$esp")
    node=$(jq -er '.node' <<<"$esp")
    partition=${node#"$device"}
    partition=${partition#p}
    [[ $node == "$device"* && $partition =~ ^[1-9][0-9]*$ ]] ||
        fail 'Could not identify the EFI partition number on the selected disk.'
    uuid=$(jq -er '.uuid | select(test("^[0-9a-fA-F-]{36}$"))' <<<"$esp")
    efi_path=${loader//\//\\}

    current=$(efibootmgr --verbose)
    entry=$(boot_entry "$current" "$uuid" "$efi_path")
    while IFS= read -r pending; do
        if [[ $pending =~ $pending_pattern ]]; then
            pending=${BASH_REMATCH[1],,}
            if [[ $pending == "$entry" ]]; then
                printf 'Boot%s is already scheduled for the next restart.\n' "${entry^^}"
                return
            fi
            fail "Boot${pending^^} is already scheduled. Clear it before scheduling Hop."
        fi
    done <<<"$current"

    model=$(jq -r '.model // "unknown model"' <<<"$disk")
    serial=$(jq -r '.serial // "unknown serial"' <<<"$disk")
    printf 'Boot once from %s | %s | %s | %s\n' "$device" "$model" "$serial" "$loader"
    printf 'Type %s to schedule this boot: ' "${target##*/}"
    IFS= read -r confirmation && [[ $confirmation == "${target##*/}" ]] ||
        fail 'UEFI boot scheduling cancelled.'

    latest=$(bash "$hop_dir/disk-info.sh" "$target" installed) || return
    [[ $(jq -c '[.path, ."maj:min"]' <<<"$latest") == "$(jq -c '[.path, ."maj:min"]' <<<"$disk")" ]] ||
        fail 'The selected disk changed.'
    latest=$(bash "$hop_dir/inspect-esp.sh" "$device" "$requested_loader") || return
    [[ $latest == "$esp" ]] || fail 'The selected EFI partition changed.'
    current=$(efibootmgr --verbose)
    if grep -qi '^BootNext:' <<<"$current"; then
        fail 'Another UEFI boot was scheduled while waiting for confirmation.'
    fi
    entry=$(boot_entry "$current" "$uuid" "$efi_path")
    if [[ -z $entry ]]; then
        current=$(efibootmgr --create-only --disk "$device" --part "$partition" \
            --loader "$efi_path" --label 'Hop Linux' --verbose)
        entry=$(boot_entry "$current" "$uuid" "$efi_path")
        [[ -n $entry ]] || fail 'Could not identify the new UEFI boot entry.'
    fi
    efibootmgr --bootnext "${entry^^}"
    printf 'Boot%s scheduled for the next restart.\n' "${entry^^}"
}

boot_once() {
    local target='' loader=''
    while (( $# )); do
        case $1 in
            --help|-h)
                printf '%s\n' 'Usage: hop boot-once DISK [--efi-loader PATH]'
                return
                ;;
            --efi-loader)
                (( $# >= 2 )) && [[ -n $2 ]] || fail "$1 needs a value."
                loader=$2
                shift 2
                ;;
            --*) fail "Unknown option: $1" ;;
            *) [[ -z $target ]] || fail 'Specify one destination drive.'; target=$1; shift ;;
        esac
    done
    [[ -n $target ]] || fail 'Specify a destination drive.'
    (( EUID == 0 )) || fail 'Scheduling a UEFI boot requires root access.'
    command -v efibootmgr >/dev/null || fail 'Install efibootmgr to schedule a UEFI boot.'
    schedule_boot "$target" "$loader"
}
