#!/usr/bin/env bash
set -euo pipefail

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

source_path=$1
loader=${2:-}
export LC_ALL=C
loader_pattern='^/efi/([a-z0-9_.-]+/)+[a-z0-9_.-]+\.efi$'
[[ -z $loader || ${loader,,} =~ $loader_pattern ]] ||
    fail 'Specify an EFI loader path such as /EFI/BOOT/BOOTX64.EFI.'

for utility in sfdisk jq mdir; do
    command -v "$utility" >/dev/null || fail "Missing required utility: $utility"
done

table=$(sfdisk --json -- "$source_path")
jq -e '.partitiontable | .label == "gpt" and .sectorsize == 512' <<<"$table" >/dev/null ||
    fail 'Install in UEFI mode with GPT and 512-byte logical sectors.'
esp=$(jq -ce '
    [.partitiontable.partitions[] |
        select((.type | ascii_downcase) == "c12a7328-f81f-11d2-ba4b-00a0c93ec93b")]
    | if length == 1 then .[0] else empty end
' <<<"$table") || fail 'The installation image must have exactly one EFI System Partition.'
start=$(jq -er '.start | select(type == "number" and . > 0)' <<<"$esp") ||
    fail 'The EFI System Partition has an invalid offset.'
[[ $start =~ ^[1-9][0-9]{0,15}$ ]] && (( start <= 9223372036854775807 / 512 )) ||
    fail 'The EFI System Partition has an invalid offset.'
volume="$source_path@@$((start * 512))"
if [[ -z $loader ]]; then
    fallback=/EFI/BOOT/BOOTX64.EFI
    if entry=$(mdir -b -i "$volume" "::$fallback" 2>/dev/null) &&
       [[ ${entry,,} == "::${fallback,,}" ]]; then
        loader=$fallback
    else
        listing=$(mdir -b -s -i "$volume" '::/EFI' 2>/dev/null) ||
            fail 'No EFI loader found. Pass --efi-loader with its path.'
        candidates=()
        while IFS= read -r candidate; do
            candidate=${candidate#::}
            lower=${candidate,,}
            [[ $lower =~ $loader_pattern && $lower != /efi/microsoft/* ]] || continue
            case ${lower##*/} in
                grubx64.efi|shimx64.efi|systemd-bootx64.efi|limine_x64.efi)
                    candidates+=("$candidate")
                    ;;
            esac
        done <<<"$listing"
        case ${#candidates[@]} in
            0) fail 'No EFI loader found. Pass --efi-loader with its path.' ;;
            1) loader=${candidates[0]} ;;
            *)
                printf 'Several EFI loaders were found. Pass --efi-loader with one of these paths:\n' >&2
                printf '  %s\n' "${candidates[@]}" >&2
                exit 1
                ;;
        esac
    fi
fi
entry=$(mdir -b -i "$volume" "::$loader")
[[ ${entry,,} == "::${loader,,}" ]] || fail 'The EFI loader path must name a file.'
jq -c --arg loader "$loader" '. + {loader: $loader}' <<<"$esp"
