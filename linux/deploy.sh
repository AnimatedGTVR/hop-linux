#!/usr/bin/env bash

deploy() {
    local image='' target='' loader=/EFI/BOOT/BOOTX64.EFI
    local image_fd source size disk device capacity confirmation current
    while (( $# )); do
        case $1 in
            --help|-h)
                printf '%s\n' 'Usage: hop deploy IMAGE DISK [--efi-loader PATH]'
                return
                ;;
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
    for utility in lsblk wipefs jq python3; do
        command -v "$utility" >/dev/null || fail "Missing required utility: $utility"
    done

    disk=$(bash "$hop_dir/disk-info.sh" "$target" empty)
    device=$(jq -er '.path' <<<"$disk")
    capacity=$(jq -er '.size' <<<"$disk")
    inspect_image "$image" "$loader"
    (( size <= capacity )) || fail 'The installation image is larger than the destination.'
    if (( size < capacity )); then
        command -v sgdisk >/dev/null || fail 'Install sgdisk to deploy to a larger disk.'
    fi

    jq -r '"Destination: \(.path) | \(.model // "unknown model") | \(.serial // "unknown serial")"' <<<"$disk"
    awk -v bytes="$capacity" 'BEGIN { printf "Capacity: %.1f GiB\n", bytes / (1024 ^ 3) }'
    printf 'Type %s to write this disk: ' "${target##*/}"
    IFS= read -r confirmation && [[ $confirmation == "${target##*/}" ]] ||
        fail 'Deployment cancelled.'

    python3 "$hop_dir/disk_backend.py" write -- "$target" "$disk" "$image_fd" "$size"
    if (( size < capacity )); then
        current=$(bash "$hop_dir/disk-info.sh" "$target" installed) ||
            fail 'The image was copied, but the destination could not be identified for GPT relocation.'
        [[ $(jq -c '[.path, ."maj:min", .size]' <<<"$current") == "$(jq -c '[.path, ."maj:min", .size]' <<<"$disk")" ]] ||
            fail 'The image was copied, but the destination changed before GPT relocation.'
        sgdisk --move-second-header "$device" ||
            fail 'The image was copied, but GPT relocation failed.'
    fi
    printf 'Done. Boot the destination drive in UEFI mode using %s.\n' "$loader"
}
