<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/brand/hop-linux.svg">
    <img src="assets/brand/hop-lockup-light.svg" alt="hop" width="400">
  </picture>
</p>

<p align="center"><b>Install another Linux distro on a separate drive. No USB stick.</b></p>

<p align="center">
  <a href="linux/README.md">Linux setup and verification</a> ·
  <a href="#windows">Windows edition</a> ·
  <a href="CHANGELOG.md">Changelog</a>
  <br>
  <strong>English</strong> · <a href="README.vi.md">Tiếng Việt</a>
</p>

## Run Hop from Linux

Hop for Linux runs a distro’s graphical installer in QEMU, then copies the
installed system to a separate empty internal drive. The installer sees a
virtual disk, and the existing Linux and Windows drives stay out of the VM.

Get started from the repository root:

```sh
./linux/hop --help
./linux/hop distros
./linux/hop disks
```

The download list includes **CachyOS**, **Abora OS**, **Void Linux**, and
**Nobara**. Download the x86-64 ISO you want and use it with `./linux/hop stage`. After shutting
down the VM, run `./linux/hop verify installed.img` to check the image before
deploying it. After deployment, `./linux/hop boot-once` can schedule the new drive
for the next restart.
The [Linux guide](linux/README.md) covers QEMU and OVMF setup, testing the
installed image, selecting the destination drive, and booting it with UEFI.

The Linux port is experimental. Each distro still needs an end-to-end test
from ISO boot through native boot on the destination drive.

## Windows

<p align="center">
  <img src="docs/screenshot.png" alt="The Windows edition of Hop showing the space allocation screen" width="760">
</p>

The original Windows edition prepares a Linux installation from Windows 10 or
11. The following instructions and compatibility table apply to that edition.

## Get started

1. [Download `hop.exe`](https://github.com/Arjun-Ingole/hop/releases/latest/download/hop.exe) and open it. There's nothing to install.
2. SmartScreen may warn you, because hop isn't code-signed yet. Click **More info**, then **Run anyway**.
3. Pick a system and a size, then click **Install**.

New to this? Read [Your first install](https://arjun-ingole.github.io/hop/guides/first-install/). Stuck? See [Fix a problem](https://arjun-ingole.github.io/hop/guides/fix-a-problem/).

## What it does

- **Downloads from official sources** and checks the checksum. Or use an ISO you already have: hop recognises it by what's inside.
- **Changes nothing until you click Start.** It checks your PC first.
- **Frees stuck space.** When Windows won't shrink a drive that has room, **Make room** moves what's in the way. If that's not enough, hop's shrink tool does it from outside Windows.
- **Goes where there's room:** C:, another drive, free space, or a second disk inside the PC.
- **Tells you what to click** in the Linux installer, and keeps the steps with you through the restart.
- **Undoes everything.** **Undo** gives the space back to the drive it came from.
- **Can replace Windows** for the systems marked below. It's a separate choice, and you have to type ERASE.

<p align="center">
  <img src="docs/make-room.gif" alt="A drive bar with 92 GB free that Windows can't release. After Make room, the mark moves back and hop can use all of it" width="760">
</p>

## Systems

| System | Second disk | Replace Windows | Secure Boot on |
| --- | :-: | :-: | :-: |
| Ubuntu, Xubuntu, Ubuntu Budgie, Ubuntu Cinnamon, Edubuntu, Ubuntu Studio | ✓ | ✓ | ✓ |
| elementary OS, Fedora Workstation, Ultramarine | ✓ | ✓ | ✓ |
| Linux Mint (Cinnamon, Xfce, MATE) | | | ✓ |
| Zorin OS, Debian | | ✓ | ✓ |
| Pop!_OS | ✓ | | |
| Arch Linux | ✓ | ✓ | |
| Omarchy | | ✓ | |
| CachyOS | | | |

Every system can go next to Windows on the disk Windows is on. A blank in **Secure Boot on** means you need to turn Secure Boot off first. Omarchy also needs BitLocker fully off.

- **Your own ISO:** other Ubuntu-based ISOs should work too.
- **Not supported:**
  - Kubuntu, because one of its files is too big for FAT32.
  - Lubuntu and Ubuntu Unity: they're listed in the app but refused for now, until hop has seen them start after installing.

Not sure which to pick? See [Which system should I pick?](https://arjun-ingole.github.io/hop/guides/choose-a-system/)

**You need** Windows 10 (1803 or newer) or 11, on a UEFI PC with a GPT disk. That's nearly every PC sold with them. Linux has to go on a disk inside the PC, not a USB drive.

## How it works

A USB installer is just a FAT32 drive with the ISO's files on it. hop makes the same thing on your internal disk:

```
Before   [ EFI ][ C: Windows                              ][ Recovery ]
After    [ EFI ][ C: Windows       ][ Installer ][ Linux  ][ Recovery ]
```

1. **Download** the ISO and check it.
2. **Make room** after the drive you chose. hop uses free space first, and only shrinks the drive if it has to.
3. **Copy** the ISO's files onto a small FAT32 partition, and check each one.
4. **Add a startup entry** for the next restart only, using the ISO's signed boot loader.
5. **Restart.** The Linux installer installs into the space hop made.

The full design is in [How hop works](docs/ARCHITECTURE.md).

## Build it

You need the .NET SDK, on any OS:

```
dotnet build -c Release
```

The result is `bin/Release/hop.exe`. To help, or to add a Linux system, see [Contributing](CONTRIBUTING.md).

## License

[MIT](LICENSE). Instrument Sans is under the SIL Open Font License. Linux logos belong to their projects and are listed in [SOURCES.md](assets/logos/SOURCES.md). hop isn't affiliated with any of them.
