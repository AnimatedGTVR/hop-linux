#!/usr/bin/env bash
set -euo pipefail

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

source_path=$1
loader=$2
export LC_ALL=C
loader_pattern='^/efi/([a-z0-9_.-]+/)+[a-z0-9_.-]+\.efi$'
[[ ${loader,,} =~ $loader_pattern ]] ||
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
mdir -i "$source_path@@$((start * 512))" "::$loader" >/dev/null
printf '%s\n' "$esp"
