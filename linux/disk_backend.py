#!/usr/bin/env python3
"""Stage a Linux installation in a VM and deploy it to a separate disk."""

import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys


GIB = 1024 ** 3
DEFAULT_LOADER = '/EFI/BOOT/BOOTX64.EFI'
ESP_TYPE = 'c12a7328-f81f-11d2-ba4b-00a0c93ec93b'
def run(*args, capture=False, **kwargs):
    return subprocess.run(args, check=True, text=True, capture_output=capture, **kwargs).stdout


def disk_info(path, *, empty=True):
    if path.parent != Path('/dev/disk/by-id') or not path.is_symlink():
        raise ValueError('Select a whole disk by its /dev/disk/by-id symlink.')
    device = path.resolve(strict=True)
    device_stat = device.stat()
    if not stat.S_ISBLK(device_stat.st_mode):
        raise ValueError('The destination must be a block device.')
    columns = 'PATH,TYPE,SIZE,MODEL,SERIAL,TRAN,RO,RM,LOG-SEC,MAJ:MIN,MOUNTPOINTS'
    disks = json.loads(run('lsblk', '--json', '--tree', '--bytes', '--output', columns,
                           str(device), capture=True))['blockdevices']
    if len(disks) != 1:
        raise ValueError('Could not identify the selected disk.')
    disk = disks[0]
    number = f'{os.major(device_stat.st_rdev)}:{os.minor(device_stat.st_rdev)}'
    if (disk['type'] != 'disk' or disk['maj:min'] != number or disk['ro'] or disk['rm']
            or disk['tran'] in ('usb', 'iscsi', 'fc', 'nbd')):
        raise ValueError('Select a writable internal disk.')
    if empty and (disk.get('children') or any(disk['mountpoints'] or [])):
        raise ValueError('Select an empty, writable, unmounted internal disk with no partitions.')
    if disk['log-sec'] != 512:
        raise ValueError('The destination must use 512-byte logical sectors.')
    return device, device_stat.st_rdev, disk


def find_esp(source, loader):
    if not re.fullmatch(r'/EFI/(?:[\w.-]+/)+[\w.-]+\.efi', loader, re.ASCII | re.IGNORECASE):
        raise ValueError('Specify an EFI loader path such as /EFI/BOOT/BOOTX64.EFI.')
    for utility in ('sfdisk', 'mdir'):
        if shutil.which(utility) is None:
            raise ValueError(f'Missing required utility: {utility}')
    table = json.loads(run('sfdisk', '--json', source, capture=True)).get('partitiontable', {})
    if table.get('label') != 'gpt' or table.get('sectorsize') != 512:
        raise ValueError('Install in UEFI mode with GPT and 512-byte logical sectors.')
    esps = [part for part in table['partitions'] if part['type'].lower() == ESP_TYPE]
    if len(esps) != 1:
        raise ValueError('The installation image must have exactly one EFI System Partition.')
    esp = esps[0]
    run('mdir', '-i', f"{source}@@{esp['start'] * 512}", f'::{loader}', capture=True)
    return esp


def image_esp(image, loader):
    # Inspect the same open file that deployment will copy.
    return find_esp(f'/proc/{os.getpid()}/fd/{image.fileno()}', loader)


def image_size(image):
    try:
        fcntl.flock(image, fcntl.LOCK_SH | fcntl.LOCK_NB)
    except BlockingIOError:
        raise ValueError('Shut down the installer VM before checking or deploying the image.') from None
    info = os.fstat(image.fileno())
    if not stat.S_ISREG(info.st_mode) or info.st_size < 32 * GIB:
        raise ValueError('Select a regular Hop installation image of at least 32 GiB.')
    return info.st_size


def check_destination(fd, target, number, disk):
    if os.fstat(fd).st_rdev != number or disk_info(target)[1:] != (number, disk):
        raise ValueError('The selected disk changed.')
    source = f'/proc/{os.getpid()}/fd/{fd}'
    if run('wipefs', '--noheadings', '--output', 'TYPE', source, capture=True).strip():
        raise ValueError('The destination has existing disk signatures.')


def describe_destination(device, disk, size):
    if size > disk['size']:
        raise ValueError('The installation image is larger than the destination.')
    print(f"Destination: {device} | {disk['model']} | {disk['serial']} | "
          f"{disk['size'] / GIB:.1f} GiB")


def verify(args):
    with args.image.open('rb') as image:
        size = image_size(image)
        image_esp(image, args.efi_loader)
    print(f'Image: {size / GIB:.1f} GiB, GPT, 512-byte logical sectors')
    print(f'EFI loader found: {args.efi_loader}')
    if args.disk is not None:
        device, number, disk = disk_info(args.disk)
        describe_destination(device, disk, size)
        fd = os.open(device, os.O_RDONLY | os.O_EXCL | os.O_CLOEXEC | os.O_NOFOLLOW)
        try:
            check_destination(fd, args.disk, number, disk)
        finally:
            os.close(fd)
        print('Destination passed the read-only checks.')


def deploy(args):
    if os.geteuid() != 0:
        raise ValueError('Deployment requires root access to write the selected disk.')
    loader = args.efi_loader
    for utility in ('lsblk', 'wipefs'):
        if shutil.which(utility) is None:
            raise ValueError(f'Missing required utility: {utility}')

    target = args.disk
    device, number, disk = disk_info(target)
    with args.image.open('rb') as image:
        size = image_size(image)
        describe_destination(device, disk, size)
        if size < disk['size'] and shutil.which('sgdisk') is None:
            raise ValueError('Install sgdisk to deploy to a larger disk.')
        image_esp(image, loader)
        if input(f'Type {target.name} to write this disk: ') != target.name:
            raise ValueError('Deployment cancelled.')

        fd = os.open(device, os.O_WRONLY | os.O_EXCL | os.O_CLOEXEC | os.O_NOFOLLOW)
        with os.fdopen(fd, 'wb') as destination:
            check_destination(fd, target, number, disk)
            print('Writing the installed system. This can take several minutes.', flush=True)
            shutil.copyfileobj(image, destination, length=8 * 1024 * 1024)
            destination.flush()
            os.fsync(fd)

    # The kernel must allow partition discovery after releasing the exclusive writer.
    if size < disk['size']:
        if target.resolve(strict=True) != device or device.stat().st_rdev != number:
            raise ValueError('The destination changed before GPT relocation.')
        run('sgdisk', '--move-second-header', str(device))
    print(f'Done. Boot the destination drive in UEFI mode using {loader}.')


def boot_entry(output, part_uuid, efi_path):
    for line in output.splitlines():
        entry = re.match(r'Boot([0-9A-F]{4})\*', line, re.IGNORECASE)
        if (entry and f',{part_uuid.lower()},' in line.lower()
                and f'file({efi_path.lower()})' in line.lower()):
            return entry[1]
    return None


def boot_once(args):
    if os.geteuid() != 0:
        raise ValueError('Scheduling a UEFI boot requires root access.')
    if shutil.which('efibootmgr') is None:
        raise ValueError('Install efibootmgr to schedule a UEFI boot.')
    device, number, disk = disk_info(args.disk, empty=False)
    esp = find_esp(str(device), args.efi_loader)
    partition = re.fullmatch(re.escape(str(device)) + r'p?([1-9][0-9]*)', esp['node'])
    if not partition:
        raise ValueError('Could not identify the EFI partition number on the selected disk.')
    efi_path = args.efi_loader.replace('/', chr(92))
    current = run('efibootmgr', '--verbose', capture=True)
    entry = boot_entry(current, esp['uuid'], efi_path)
    pending = re.search(r'^BootNext:\s*([0-9A-F]{4})', current, re.MULTILINE | re.IGNORECASE)
    if pending:
        if entry and pending[1].lower() == entry.lower():
            print(f'Boot{entry} is already scheduled for the next restart.')
            return
        raise ValueError(f'Boot{pending[1]} is already scheduled. Clear it before scheduling Hop.')
    print(f"Boot once from {device} | {disk['model']} | {disk['serial']} | {args.efi_loader}")
    if input(f'Type {args.disk.name} to schedule this boot: ') != args.disk.name:
        raise ValueError('UEFI boot scheduling cancelled.')
    if disk_info(args.disk, empty=False)[1] != number or find_esp(str(device), args.efi_loader) != esp:
        raise ValueError('The selected EFI partition changed.')
    current = run('efibootmgr', '--verbose', capture=True)
    if re.search(r'^BootNext:', current, re.MULTILINE):
        raise ValueError('Another UEFI boot was scheduled while waiting for confirmation.')
    entry = boot_entry(current, esp['uuid'], efi_path)
    if entry is None:
        output = run('efibootmgr', '--create-only', '--disk', str(device),
                     '--part', partition[1], '--loader', efi_path, '--label', 'Hop Linux',
                     '--verbose', capture=True)
        entry = boot_entry(output, esp['uuid'], efi_path)
        if entry is None:
            raise ValueError('Could not identify the new UEFI boot entry.')
    run('efibootmgr', '--bootnext', entry)
    print(f'Boot{entry} scheduled for the next restart.')


def main():
    parser = argparse.ArgumentParser(prog='hop', description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    checker = commands.add_parser('verify', help='check the image partition table and EFI loader')
    checker.add_argument('image', type=Path)
    checker.add_argument('--disk', type=Path, help='also check an empty destination disk')
    checker.add_argument('--efi-loader', default=DEFAULT_LOADER)
    writer = commands.add_parser('deploy', help='write the installed image to an empty disk')
    writer.add_argument('image', type=Path)
    writer.add_argument('disk', type=Path)
    writer.add_argument('--efi-loader', default=DEFAULT_LOADER)
    boot = commands.add_parser('boot-once', help='schedule the deployed drive for the next UEFI boot')
    boot.add_argument('disk', type=Path)
    boot.add_argument('--efi-loader', default=DEFAULT_LOADER)
    args = parser.parse_args()
    try:
        if args.command == 'verify':
            verify(args)
        elif args.command == 'deploy':
            deploy(args)
        else:
            boot_once(args)
    except (OSError, ValueError, EOFError, subprocess.CalledProcessError) as error:
        print(f'hop: {getattr(error, "stderr", None) or error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
