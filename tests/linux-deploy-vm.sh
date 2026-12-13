#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

if (( $# != 3 )); then
    printf 'Usage: bash tests/linux-deploy-vm.sh DEBIAN_CLOUD_QCOW2 OVMF_CODE OVMF_VARS\n' >&2
    exit 1
fi
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
base=$(realpath -e -- "$1")
code=$(realpath -e -- "$2")
template=$(realpath -e -- "$3")
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
cd "$fixture"

qemu-img create -f qcow2 -F qcow2 -b "$base" host.qcow2 12G
qemu-img create -f qcow2 target.qcow2 33G

# This EFI program gives the boot test an observable result in a fresh VM.
cat > boot.c <<'EOF'
void efi_main(void) {
    __asm__ volatile ("outl %%eax, %%dx" : : "a"(42), "d"(0xf4));
    for (;;) __asm__ volatile ("hlt");
}
EOF
clang --target=x86_64-pc-win32-coff -ffreestanding -fno-stack-protector -c boot.c -o boot.obj
lld-link /subsystem:efi_application /entry:efi_main /nodefaultlib /out:BOOTX64.EFI boot.obj

mkdir seed
cp -r -- "$root/linux" seed/
cp -- "$template" guest-vars.fd
truncate -s 31M seed/efi.img
mkfs.fat -F16 seed/efi.img
mmd -i seed/efi.img ::/EFI ::/EFI/BOOT
mcopy -i seed/efi.img BOOTX64.EFI ::/EFI/BOOT/
cat > seed/meta-data <<'EOF'
instance-id: hop-deployment-test
local-hostname: hop-deployment-test
EOF
cat > seed/user-data <<'EOF'
#cloud-config
runcmd:
  - [mkdir, -p, /mnt/hop-test]
  - [mount, -o, ro, /dev/disk/by-label/cidata, /mnt/hop-test]
  - |
    bash /mnt/hop-test/deploy-test.sh >/var/log/hop-test.log 2>&1
    result=$?
    cat /var/log/hop-test.log >/dev/ttyS0
    if [ "$result" -eq 0 ]; then
      reboot
    else
      poweroff
    fi
    exit "$result"
EOF
cat > seed/deploy-test.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
echo 'Hop deployment test started.'
export DEBIAN_FRONTEND=noninteractive
apt-get -o Acquire::Retries=2 update
apt-get -o Acquire::Retries=2 install -y --no-install-recommends fdisk gdisk jq mtools efibootmgr

cd /var/tmp
hop=/mnt/hop-test/linux/hop
host=/dev/disk/by-id/virtio-HOP-HOST
target=/dev/disk/by-id/virtio-HOP-TARGET
udevadm settle
test -b "$host" && test -b "$target"
truncate -s 32G installed.img
printf 'label: gpt\nstart=2048,size=63488,type=U\n' | sfdisk installed.img
dd if=/mnt/hop-test/efi.img of=installed.img bs=1M seek=1 conv=notrunc status=none

if output=$("$hop" verify installed.img --disk "$host" 2>&1); then
    echo 'Hop accepted the running guest system disk as a destination.'
    exit 1
fi
[[ $output == *'no partitions'* ]]
"$hop" verify installed.img --disk "$target"

if "$hop" deploy installed.img "$target" <<<WRONG; then
    echo 'Hop accepted the wrong disk confirmation.'
    exit 1
fi
"$hop" verify installed.img --disk "$target"

"$hop" deploy installed.img "$target" --verify-write <<<virtio-HOP-TARGET
echo 'HOP DEPLOYMENT PASSED'

before=$(efibootmgr)
order=$(sed -n 's/^BootOrder: //p' <<<"$before")
guest_boot=$(sed -n 's/^BootCurrent: //p' <<<"$before")
[[ -n $order && $guest_boot =~ ^[0-9A-Fa-f]{4}$ ]]
efibootmgr --bootnext "$guest_boot"
if output=$("$hop" boot-once "$target" <<<virtio-HOP-TARGET 2>&1); then
    echo 'Hop replaced the existing BootNext.'
    exit 1
fi
[[ $output == *'already scheduled'* ]]
[[ $(efibootmgr | sed -n 's/^BootNext: //p') == "$guest_boot" ]]
efibootmgr --delete-bootnext

"$hop" boot-once "$target" <<<virtio-HOP-TARGET
after=$(efibootmgr)
next=$(sed -n 's/^BootNext: //p' <<<"$after")
[[ $next =~ ^[0-9A-Fa-f]{4}$ && $next != "$guest_boot" ]]
[[ $(sed -n 's/^BootOrder: //p' <<<"$after") == "$order" ]]
output=$("$hop" boot-once "$target")
[[ $output == *'already scheduled for the next restart'* ]]
echo 'HOP BOOTNEXT PASSED'
EOF

xorriso -as mkisofs -quiet -J -r -V cidata -o seed.iso seed
set +e
timeout 360 qemu-system-x86_64 -machine q35,accel=kvm:tcg -smp 2 -m 2048 \
    -display none -serial stdio -monitor none -nic user,model=virtio-net-pci \
    -drive if=pflash,format=raw,readonly=on,file="$code" \
    -drive if=pflash,format=raw,file=guest-vars.fd \
    -drive if=none,id=host,format=qcow2,file=host.qcow2 \
    -device virtio-blk-pci,drive=host,serial=HOP-HOST,bootindex=1 \
    -drive if=none,id=target,format=qcow2,file=target.qcow2,discard=unmap,detect-zeroes=unmap \
    -device virtio-blk-pci,drive=target,serial=HOP-TARGET \
    -drive media=cdrom,readonly=on,file=seed.iso,format=raw \
    -device isa-debug-exit,iobase=0xf4,iosize=0x04 | tee guest.log
statuses=("${PIPESTATUS[@]}")
set -e
if (( statuses[0] != 85 || statuses[1] != 0 )); then
    printf 'The deployment VM did not reboot into the target (QEMU status %s).\n' "${statuses[0]}" >&2
    exit 1
fi
grep -q '^HOP DEPLOYMENT PASSED' guest.log
grep -q '^HOP BOOTNEXT PASSED' guest.log
printf 'The guest rebooted into the deployed drive through BootNext.\n'

cp -- "$template" fresh-vars.fd
set +e
timeout 75 qemu-system-x86_64 -machine q35,accel=kvm:tcg -smp 2 -m 1024 \
    -display none -serial none -monitor none \
    -drive if=pflash,format=raw,readonly=on,file="$code" \
    -drive if=pflash,format=raw,file=fresh-vars.fd \
    -drive if=none,id=target,format=qcow2,file=target.qcow2 \
    -device virtio-blk-pci,drive=target,bootindex=1 \
    -device isa-debug-exit,iobase=0xf4,iosize=0x04
result=$?
set -e
if (( result != 85 )); then
    printf 'The deployed drive failed its standalone UEFI boot (status %s).\n' "$result" >&2
    exit 1
fi
printf 'The deployed drive booted with fresh UEFI variables.\n'
