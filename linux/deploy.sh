#!/usr/bin/env bash

deploy() {
    local image='' target='' loader='' verify_write=0
    local image_esp destination_esp identity
    local -a write_options=() relocate=()
    local image_fd source size disk device capacity confirmation current
    while (( $# )); do
        case $1 in
            --help|-h)
                printf '%s\n' 'Usage: hop deploy IMAGE DISK [--efi-loader PATH] [--verify-write]'
                return
                ;;
            --verify-write) verify_write=1; shift ;;
            --efi-loader)
                (( $# >= 2 )) && [[ -n $2 ]] || fail "$1 needs a value."
                loader=$2
                shift 2
                ;;
            --*) fail "Unknown option: $1" ;;
            *)
                if [[ -z $image ]]; then
                    image=$1
                elif [[ -z $target ]]; then
                    target=$1
                else
                    fail 'Specify one installation image and one destination drive.'
                fi
                shift
                ;;
        esac
    done
    [[ -n $image && -n $target ]] || fail 'Specify an installation image and a destination drive.'
    (( EUID == 0 )) || fail 'Deployment requires root access to write the selected disk.'
    local utility
    for utility in lsblk wipefs jq python3 sfdisk; do
        command -v "$utility" >/dev/null || fail "Missing required utility: $utility"
    done

    disk=$(bash "$hop_dir/disk-info.sh" "$target" empty)
    device=$(jq -er '.path' <<<"$disk")
    capacity=$(jq -er '.size' <<<"$disk")
    inspect_image "$image" "$loader"
    (( size <= capacity )) || fail 'The installation image is larger than the destination.'
    if (( size < capacity )); then
        if [[ $(LC_ALL=C sfdisk --help) == *--relocate* ]]; then
            relocate=(sfdisk --lock=yes --relocate gpt-bak-std -- "$device")
        elif command -v sgdisk >/dev/null; then
            relocate=(sgdisk --move-second-header "$device")
        else
            fail 'Install a version of sfdisk with --relocate support, or install sgdisk.'
        fi
    fi

    jq -r '"Destination: \(.path) | \(.model // "unknown model") | \(.serial // "unknown serial")"' <<<"$disk"
    awk -v bytes="$capacity" 'BEGIN { printf "Capacity: %.1f GiB\n", bytes / (1024 ^ 3) }'
    printf 'Type %s to write this disk: ' "${target##*/}"
    IFS= read -r confirmation && [[ $confirmation == "${target##*/}" ]] ||
        fail 'Deployment cancelled.'

    if (( verify_write )); then
        command -v cmp >/dev/null || fail 'Install cmp to verify the full write.'
        write_options+=(--verify-write)
    fi
    python3 "$hop_dir/disk_backend.py" write "${write_options[@]}" -- \
        "$target" "$disk" "$image_fd" "$size"

    identity=$(jq -c '[.path, ."maj:min", .size, .serial]' <<<"$disk")
    current=$(bash "$hop_dir/disk-info.sh" "$target" installed) ||
        fail 'The image was copied, but the destination could not be identified.'
    [[ $(jq -c '[.path, ."maj:min", .size, .serial]' <<<"$current") == "$identity" ]] ||
        fail 'The image was copied, but the destination changed after writing.'
    if (( size < capacity )); then
        "${relocate[@]}" ||
            fail 'The image was copied, but GPT relocation failed.'
    fi

    printf 'Checking the partition table and EFI loader on the destination.\n'
    sfdisk --verify -- "$device" ||
        fail 'The image was copied, but the destination failed the GPT check.'
    destination_esp=$(bash "$hop_dir/inspect-esp.sh" "$device" "$loader") ||
        fail 'The image was copied, but the destination failed the EFI loader check.'
    [[ $(jq -Sc 'del(.node)' <<<"$destination_esp") == "$(jq -Sc 'del(.node)' <<<"$image_esp")" ]] ||
        fail 'The image was copied, but the destination EFI partition differs from the image.'
    printf 'Done. Boot the destination drive in UEFI mode using %s.\n' "$loader"
}
