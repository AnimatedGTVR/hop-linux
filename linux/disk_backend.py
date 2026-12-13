#!/usr/bin/env python3
"""Perform operations that need exclusive access to a physical disk."""

import argparse
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys


GIB = 1024 ** 3


def run(*args, capture=False, **kwargs):
    return subprocess.run(args, check=True, text=True, capture_output=capture, **kwargs).stdout


def disk_info(path):
    check = Path(__file__).with_name('disk-info.sh')
    disk = json.loads(run('bash', str(check), str(path), 'empty', capture=True))
    major, minor = map(int, disk['maj:min'].split(':'))
    return Path(disk['path']), os.makedev(major, minor), disk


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


def write_image(args):
    if os.geteuid() != 0:
        raise ValueError('Deployment requires root access to write the selected disk.')
    expected = json.loads(args.disk_info)
    device, number, disk = disk_info(args.disk)
    if disk != expected:
        raise ValueError('The selected disk changed.')
    with os.fdopen(os.dup(args.image_fd), 'rb') as image:
        info = os.fstat(image.fileno())
        if (not stat.S_ISREG(info.st_mode) or info.st_size != args.size
                or not 32 * GIB <= info.st_size <= disk['size']):
            raise ValueError('The installation image changed or no longer fits the destination.')

        access = os.O_RDWR if args.verify_write else os.O_WRONLY
        fd = os.open(device, access | os.O_EXCL | os.O_CLOEXEC | os.O_NOFOLLOW)
        with os.fdopen(fd, 'wb') as destination:
            check_destination(fd, args.disk, number, disk)
            print('Writing the installed system. This can take several minutes.', flush=True)
            shutil.copyfileobj(image, destination, length=8 * 1024 * 1024)
            destination.flush()
            os.fsync(fd)
            if args.verify_write:
                print('Comparing the destination with the installation image.', flush=True)
                proc_fd = f'/proc/{os.getpid()}/fd'
                # Reopen both descriptors at offset zero, keeping the destination exclusive.
                try:
                    run('cmp', '-n', str(args.size), f'{proc_fd}/{image.fileno()}', f'{proc_fd}/{fd}')
                except subprocess.CalledProcessError as error:
                    if error.returncode != 1:
                        raise
                    raise ValueError('The written data differs from the installation image.') from None


def main():
    parser = argparse.ArgumentParser(prog='hop', description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    checker = commands.add_parser('verify-disk')
    checker.add_argument('disk', type=Path)
    checker.add_argument('size', type=int)
    writer = commands.add_parser('write')
    writer.add_argument('--verify-write', action='store_true')
    writer.add_argument('disk', type=Path)
    writer.add_argument('disk_info')
    writer.add_argument('image_fd', type=int)
    writer.add_argument('size', type=int)
    args = parser.parse_args()
    try:
        if args.command == 'verify-disk':
            verify_disk(args)
        else:
            write_image(args)
    except (OSError, ValueError, EOFError, subprocess.CalledProcessError) as error:
        print(f'hop: {getattr(error, "stderr", None) or error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
