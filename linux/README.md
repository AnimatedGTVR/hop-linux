# Hop for Linux

Run a Linux installer from your existing Linux desktop, then transfer the installed
system to a separate empty internal drive. Hop gives the installer a virtual disk
and the ISO, so it cannot see your physical Linux or Windows drives. Deployment
writes only the whole drive you select. Allow time to copy the full virtual disk.

## Requirements

Use an x86-64 Linux desktop with Python 3, QEMU with GTK and a matching pair of
x86-64 OVMF firmware and variables files. Deployment also needs the util-linux
tools `lsblk`, `wipefs` and `sfdisk`, plus `sgdisk` and `mdir` (mtools).
The destination must be empty, internal, and use 512-byte logical sectors. For
native startup, your PC must support 64-bit UEFI and permit the chosen distro's
EFI loader under its Secure Boot settings.

## Install

1. Run `./linux/hop distros` for the official CachyOS, Abora OS, Void Linux and
   Nobara download pages. Download an x86-64 installer ISO and verify it using
   the instructions from its publisher.
2. Stage an installation. Adjust the OVMF paths for your distro. Pick an image
   size that fits the destination and your available host storage.

   ```sh
   ./linux/hop stage installed.img --iso installer.iso --size 64 \
     --ovmf-code /usr/share/OVMF/OVMF_CODE_4M.fd \
     --ovmf-vars /usr/share/OVMF/OVMF_VARS_4M.fd
   ```

   In the VM, install to the virtual disk using GPT, UEFI and an EFI System
   Partition on that disk. Install the x86-64 EFI loader to the standard fallback
   path `/EFI/BOOT/BOOTX64.EFI` if the installer offers the option. Use filesystem
   UUIDs or partition UUIDs for any manual mount or boot configuration, since
   Linux device names can change outside the VM. For distros that generate a
   host-specific initramfs, use the distro's generic configuration or make sure
   it includes the destination machine's storage drivers. Shut down the VM when
   the installation finishes.
3. Repeat the stage command with `--resume` and without `--iso` to test the
   installed system in the VM. Shut down the VM, then check the saved image:

   ```sh
   ./linux/hop verify installed.img
   ```

   This read-only check confirms GPT, the EFI System Partition, and the loader
   path. If the installer used a vendor path, pass the same `--efi-loader` to
   both `verify` and `deploy`.
4. Run `./linux/hop disks`. Match the empty destination to its model, serial and
   whole-disk `/dev/disk/by-id/` path. To check the destination before writing,
   run the read-only verification with `--disk`. Raw disk inspection typically
   requires root permissions.

   ```sh
   sudo ./linux/hop verify installed.img --disk /dev/disk/by-id/DESTINATION
   ```

   Once the destination passes verification, run:

   ```sh
   sudo ./linux/hop deploy installed.img /dev/disk/by-id/DESTINATION
   ```

   Hop checks the selected loader is present in the image and asks you to type
   the drive's identifier before writing. If the installer used a different
   EFI path, pass it with `--efi-loader /EFI/vendor/loader.efi`.
5. Reboot and select the new drive in the UEFI boot menu. If you specified a
   vendor loader path, use the firmware's **Boot from EFI file** option or add a
   boot option for that file in firmware setup. The VM's own UEFI entries live
   in its variables file. Your PC's existing Windows and Linux entries remain
   available.

The listed distros use their own installers. ISO boot, installation and physical
boot have yet to be verified for each distro.
