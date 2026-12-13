#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
hop="$root/linux/hop"
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT

for script in "$hop" "$root"/linux/*.sh; do
    bash -n "$script"
done
source "$root/linux/boot-once.sh"
uuid=ba841b0d-0aba-45ff-8e79-db7f93ffa18f
loader='\EFI\BOOT\BOOTX64.EFI'
entry="Boot0005* Hop Linux HD(1,GPT,$uuid,0x1000,0x400000)"
[[ $(boot_entry "$entry/File($loader)" "$uuid" "$loader") == 0005 ]]
[[ $(boot_entry "$entry/$loader" "$uuid" "$loader") == 0005 ]]
[[ -z $(boot_entry "$entry/$loader" "$uuid" '\EFI\BOOT\OTHER.EFI') ]]
printf 'UEFI entry format checks passed.\n'

if (( $# != 2 )); then
    printf 'Usage: bash tests/linux-smoke.sh OVMF_CODE OVMF_VARS\n' >&2
    exit 1
fi
code=$(realpath -e -- "$1")
template=$(realpath -e -- "$2")
export HOP_TEST_QEMU
HOP_TEST_QEMU=$(command -v qemu-system-x86_64)

cd "$fixture"
cat > boot.c <<'EOF'
/* Exit QEMU with status 85 once UEFI has loaded and executed this application. */
void efi_main(void) {
    __asm__ volatile ("outl %%eax, %%dx" : : "a"(42), "d"(0xf4));
    for (;;) __asm__ volatile ("hlt");
}
EOF
clang --target=x86_64-pc-win32-coff -ffreestanding -fno-stack-protector -c boot.c -o boot.obj
lld-link /subsystem:efi_application /entry:efi_main /nodefaultlib /out:BOOTX64.EFI boot.obj

mkdir -p iso/EFI/BOOT bin
cp -- BOOTX64.EFI iso/EFI/BOOT/
truncate -s 31M iso/efi.img
mkfs.fat -F16 iso/efi.img
mmd -i iso/efi.img ::/EFI ::/EFI/BOOT
mcopy -i iso/efi.img BOOTX64.EFI ::/EFI/BOOT/
xorriso -as mkisofs -e efi.img -no-emul-boot -o 'installer, test.iso' iso

# Use the normal stage command with a headless display and a deterministic exit.
cat > bin/qemu-system-x86_64 <<'EOF'
#!/usr/bin/env bash
args=()
while (( $# )); do
    if [[ $1 == -display ]]; then
        args+=(-display none)
        shift 2
    else
        args+=("$1")
        shift
    fi
done
timeout 75 "$HOP_TEST_QEMU" "${args[@]}" -device isa-debug-exit,iobase=0xf4,iosize=0x04
status=$?
if (( status != 85 )); then
    printf 'Expected the UEFI test application to exit QEMU with status 85, got %s.\n' "$status" >&2
    exit 1
fi
EOF
chmod +x bin/qemu-system-x86_64
export PATH="$fixture/bin:$PATH"

image='installed, test.img'
# Use a sparse fixture so the test also fits on runners with less than 32 GiB free.
truncate -s 32G "$image"
cp -- "$template" "$image.vars.fd"
stage=(stage "$image" --resume --ovmf-code "$code" --ovmf-vars "$template" --memory 1024 --cpus 2)
checksum=$(sha256sum < 'installer, test.iso')
if result=$("$hop" "${stage[@]}" --iso 'installer, test.iso' --sha256 "$(printf '%064d' 0)" 2>&1); then
    printf 'Staging accepted an incorrect ISO checksum.\n' >&2
    exit 1
fi
[[ $result == *'SHA-256 mismatch'* ]]
"$hop" "${stage[@]}" --iso 'installer, test.iso' --sha256 "${checksum%% *}"
printf 'UEFI ISO boot passed.\n'

printf 'label: gpt\nstart=2048,size=63488,type=U\n' | sfdisk "$image" >/dev/null
dd if=iso/efi.img of="$image" bs=1M seek=1 conv=notrunc status=none
"$hop" "${stage[@]}"
printf 'UEFI disk boot without the ISO passed.\n'
"$hop" verify "$image"

if result=$("$hop" verify "$image" --efi-loader /EFI/BOOT/MISSING.EFI 2>&1); then
    printf 'Verification accepted a missing EFI loader.\n' >&2
    exit 1
fi
[[ $result == *MISSING.EFI* && $result == *'not found'* ]]

exec {image_fd}<"$image"
flock -xn "$image_fd"
if result=$("$hop" verify "$image" 2>&1); then
    printf 'Verification accepted a locked image.\n' >&2
    exit 1
fi
[[ $result == *'Shut down the installer VM'* ]]
printf 'Image verification and rejection checks passed.\n'

# Some distro installers put GRUB under their own EFI directory.
flock -u "$image_fd"
mmd -i iso/efi.img ::/EFI/void_grub
mmove -i iso/efi.img ::/EFI/BOOT/BOOTX64.EFI ::/EFI/void_grub/grubx64.efi
dd if=iso/efi.img of="$image" bs=1M seek=1 conv=notrunc status=none
result=$("$hop" verify "$image")
[[ ${result,,} == *'/efi/void_grub/grubx64.efi'* ]]
mmd -i iso/efi.img ::/EFI/another
mcopy -i iso/efi.img BOOTX64.EFI ::/EFI/another/grubx64.efi
dd if=iso/efi.img of="$image" bs=1M seek=1 conv=notrunc status=none
if result=$("$hop" verify "$image" 2>&1); then
    printf 'Verification selected an EFI loader from ambiguous candidates.\n' >&2
    exit 1
fi
[[ $result == *'Several EFI loaders'* && ${result,,} == *'/efi/void_grub/grubx64.efi'* ]]
"$hop" verify "$image" --efi-loader /EFI/void_grub/grubx64.efi
printf 'Vendor EFI loader discovery and explicit selection passed.\n'

# Exercise the same GPT check used after writing to a larger drive.
truncate -s 33G "$image"
sfdisk --lock=yes --relocate gpt-bak-std -- "$image"
sfdisk --verify -- "$image"
