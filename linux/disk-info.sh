#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

target=$1
mode=$2
[[ ${target%/*} == /dev/disk/by-id && -L $target ]] ||
    fail 'Select a whole disk by its /dev/disk/by-id symlink.'
device=$(realpath -e -- "$target")
[[ -b $device ]] || fail 'The destination must be a block device.'
read -r major minor < <(stat -Lc '%t %T' -- "$device")
number="$((16#$major)):$((16#$minor))"
columns=PATH,TYPE,SIZE,MODEL,SERIAL,TRAN,RO,RM,LOG-SEC,MAJ:MIN,MOUNTPOINTS
listing=$(lsblk --json --tree --bytes --output "$columns" -- "$device")
disk=$(jq -ce '.blockdevices | if length == 1 then .[0] else empty end' <<<"$listing") ||
    fail 'Could not identify the selected disk.'
jq -e --arg number "$number" '
    .type == "disk" and ."maj:min" == $number and (.ro or .rm | not) and
    (.tran | IN("usb", "iscsi", "fc", "nbd") | not)
' <<<"$disk" >/dev/null || fail 'Select a writable internal disk.'
if [[ $mode == empty ]]; then
    jq -e '(.children // [] | length == 0) and (.mountpoints // [] | all(. == null or . == ""))' \
        <<<"$disk" >/dev/null ||
        fail 'Select an empty, writable, unmounted internal disk with no partitions.'
fi
jq -e '."log-sec" == 512' <<<"$disk" >/dev/null ||
    fail 'The destination must use 512-byte logical sectors.'
printf '%s\n' "$disk"
