#!/usr/bin/env python3
"""Perform operations that need exclusive access to a physical disk."""

import argparse
import fcntl
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys


GIB = 1024 ** 3
DEFAULT_LOADER = '/EFI/BOOT/BOOTX64.EFI'
ESP_CHECK = Path(__file__).with_name('inspect-esp.sh')


def run(*args, capture=False, **kwargs):
    return subprocess.run(args, check=True, text=True, capture_output=capture, **kwargs).stdout


def disk_info(path):
    check = Path(__file__).with_name('disk-info.sh')
    disk = json.loads(run('bash', str(check), str(path), 'empty', capture=True))
    major, minor = map(int, disk['maj:min'].split(':'))
    return Path(disk['path']), os.makedev(major, minor), disk


def find_esp(source, loader):
    return json.loads(run('bash', str(ESP_CHECK), source, loader, capture=True))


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


def verify_disk(args):
    device, number, disk = disk_info(args.disk)
    describe_destination(device, disk, args.size)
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


def main():
    parser = argparse.ArgumentParser(prog='hop', description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    checker = commands.add_parser('verify-disk')
    checker.add_argument('disk', type=Path)
    checker.add_argument('size', type=int)
    writer = commands.add_parser('deploy', help='write the installed image to an empty disk')
    writer.add_argument('image', type=Path)
    writer.add_argument('disk', type=Path)
    writer.add_argument('--efi-loader', default=DEFAULT_LOADER)
    args = parser.parse_args()
    try:
        if args.command == 'verify-disk':
            verify_disk(args)
        else:
            deploy(args)
    except (OSError, ValueError, EOFError, subprocess.CalledProcessError) as error:
        print(f'hop: {getattr(error, "stderr", None) or error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
