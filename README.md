<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/brand/hop-linux.svg">
    <img src="assets/brand/hop-lockup-light.svg" alt="hop" width="400">
  </picture>
</p>

<p align="center"><b>Install Linux next to Windows. No USB stick.</b></p>

<p align="center">
  <a href="https://github.com/Arjun-Ingole/hop/releases/latest/download/hop.exe">Download</a> ·
  <a href="https://arjun-ingole.github.io/hop/">Website</a> ·
  <a href="https://arjun-ingole.github.io/hop/guides/">Docs</a> ·
  <a href="CHANGELOG.md">Changelog</a>
  <br>
  <strong>English</strong> · <a href="README.vi.md">Tiếng Việt</a>
</p>

<p align="center">
  <img src="docs/screenshot.png" alt="The hop window: install elementary OS next to Windows, with 120 GB, above a bar showing drive C: split between Windows and Linux" width="760">
</p>

hop is one small Windows app. Pick a Linux system, drag to choose how much space it gets, click **Install** and restart. The Linux installer opens, and hop has already told you what to click.

## Run Hop from Linux

The Linux port can stage a distro installer and deploy the installed system to a
separate empty drive. See [Hop for Linux](linux/README.md).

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
