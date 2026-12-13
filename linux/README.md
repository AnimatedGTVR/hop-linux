# Hop for Linux

Run a Linux installer from your existing Linux desktop, then transfer the installed
system to a separate empty internal drive. Hop gives the installer a virtual disk
and the ISO, so it cannot see your physical Linux or Windows drives. Deployment
writes only the whole drive you select. Allow time to copy the full virtual disk.

## Requirements

Use an x86-64 Linux desktop with Bash, util-linux, QEMU with GTK and a matching
pair of x86-64 OVMF firmware and variables files. Bash runs the installer and
deployment workflow. A Python 3 helper opens the destination block device
exclusively for probing and writing. Deployment also needs the util-linux
tools `lsblk`, `wipefs` and `sfdisk`, plus `jq` and `mdir` (mtools). For a destination larger than the image, use `sfdisk` with `--relocate` support
or install `sgdisk`. Install `efibootmgr` to use `boot-once`.
The destination must be empty, internal, and use 512-byte logical sectors. For
native startup, your PC must support 64-bit UEFI and permit the chosen distro's
EFI loader under its Secure Boot settings.

## Install

1. Run `./linux/hop distros` for the official CachyOS, Abora OS, Void Linux and
   Nobara download pages. Download an x86-64 installer ISO and verify it using
   the instructions from its publisher. You can pass the published SHA-256
   digest to `stage` with `--sha256 HASH` to have Hop check the ISO before
   creating the image.
2. Stage an installation. Pick an image size that fits the destination and your
   available host storage. Hop searches common OVMF locations automatically.
   For a custom firmware location, supply both `--ovmf-code` and `--ovmf-vars`.

   ```sh
   ./linux/hop stage installed.img --iso installer.iso --size 64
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
   path. Hop checks the standard fallback path first and can detect a single
   recognized vendor loader, such as Void's `/EFI/void_grub/grubx64.efi`.
   If several loaders are found, pass the same `--efi-loader` to `verify`,
   `deploy`, and `boot-once`.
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

   Hop asks you to type the drive's identifier before writing. After the copy,
   it checks the destination's GPT and EFI loader. Add `--verify-write` if you
   also want a byte-for-byte readback before GPT relocation. That option reads
   the full image and destination and requires `cmp` (diffutils). If the installer used a different
   EFI path, pass it with `--efi-loader /EFI/vendor/loader.efi`.
5. To schedule the new drive for the next restart from your Linux session, use
   `boot-once` with the same destination and EFI loader path used during deployment:

   ```sh
   sudo ./linux/hop boot-once /dev/disk/by-id/DESTINATION
   ```

   Hop uses the deployed EFI partition and asks you to confirm the drive.
   On a UEFI host with writable EFI variables, it can create a firmware entry
   and set `BootNext` for one restart without changing the normal boot order.
   If a different boot is already scheduled, Hop leaves it in place.
   [efibootmgr documentation](https://github.com/rhboot/efibootmgr)

   You can also choose the drive directly in your firmware's boot menu.
   For a vendor loader path, use **Boot from EFI file** or add a boot option
   for that file in firmware setup.

The [Void Linux x86-64 base ISO dated 2025-02-02](https://repo-default.voidlinux.org/live/current/)
booted through Hop in QEMU and reached the `void-installer` welcome screen.
A separate manual installation from that live environment booted from Hop's
staged disk to a login prompt with the ISO removed. The guided installer was
only checked through its welcome screen.

The [CachyOS Desktop ISO 261123](https://blog.cachyos.org/blog/2611-november-release/)
completed its guided Plasma installation with systemd-boot and Btrfs, then
booted to the installed desktop in QEMU with the ISO removed. The same image
also reached the login screen on a virtual NVMe controller with fresh UEFI
variables. Abora OS, Nobara, physical-drive deployment, and native CachyOS EAC
still need end-to-end verification.

The **Linux deployment VM** workflow in GitHub Actions runs a separate
integration test. It uses a Debian guest, rejects the guest's system disk as a
destination, deploys a synthetic installation image to a blank virtual drive,
checks the full write and GPT relocation, and reboots to the deployed drive
using `boot-once`. The test checks that Hop preserves an existing `BootNext` and
the guest's normal boot order. It also boots the deployed drive in a fresh UEFI
VM. Real hardware still needs a separate test.
