# NTFS Komi

NTFS Komi is a small menu-bar app for macOS that mounts NTFS drives **read/write**.
It uses [ntfs-3g](https://github.com/tuxera/ntfs-3g) (via the [FUSE-T](https://www.fuse-t.org/) fork)
on top of FUSE-T's FSKit backend, so it needs **no kernel extension** and no lowering of macOS security settings.

Plug in an NTFS drive, click the drive icon in the menu bar, and choose to mount it writable.
Always use **Eject safely** from the menu before unplugging.

> **Supported systems:** Apple Silicon Macs (arm64) running **macOS 26 or newer** only.
> Intel Macs and older macOS versions are not supported.

## Requirements

- Apple Silicon Mac, macOS 26+.
- **FUSE-T 1.2.9** (or newer). The installer DMG bundles the official, signed FUSE-T 1.2.9 installer
  and installs it automatically if FUSE-T is missing or older.
- To build from source: Xcode Command Line Tools, and Homebrew `autoconf automake libtool pkg-config`
  for building ntfs-3g.

## Install (from the Releases DMG)

1. Download `NTFS-Komi-Installer.dmg` from the [Releases](../../releases) page and open it.
2. The installer is **not signed or notarized** by Apple. If macOS blocks it, **right-click**
   `NTFS Komi Installer.pkg` and choose **Open**, or go to
   **System Settings > Privacy & Security** and click **Open Anyway**.
3. Follow the installer. It installs NTFS Komi into Applications, FUSE-T (if needed), and a small
   privileged helper.
4. NTFS Komi then opens a setup window. Enable the **fuse-t** File System Extension in
   **System Settings > General > Login Items & Extensions** (under *File System Extensions*;
   the setup window has a button that opens this).
5. Plug in your NTFS drive and use the drive icon in the menu bar.

### Important usage notes

- **One owner at a time.** An NTFS drive must be mounted by only one system at a time: either macOS
  (through NTFS Komi) or a virtual machine (for example Parallels). Always eject it from one before
  attaching it to the other.
- **Disable Windows Fast Startup** (and hibernation) in Windows, and shut Windows down fully, before
  moving a drive to the Mac. Otherwise NTFS marks the volume as hibernated/unclean and write access
  is refused as a safety measure.
- Always use **Eject safely** before unplugging a drive.

### Uninstall

```sh
# remove the privileged helper and its sudoers rule
sudo bash "/Applications/NTFS Komi.app/Contents/Resources/install-privileged.sh" --uninstall
# then move "NTFS Komi.app" from Applications to the Trash
```
FUSE-T can be removed separately if nothing else uses it.

## Build from source

```sh
git clone https://github.com/komeilnej-cmyk/ntfs-komi.git
cd ntfs-komi

# 1. Build ntfs-3g (FUSE-T fork) + the ntfs-3g-user patch.
#    Installs into ~/.local/share/ntfs-fuse (no sudo). See patches/ for details.
./scripts/build-ntfs3g.sh

# 2a. Build the installer DMG (downloads the official FUSE-T 1.2.9 installer into vendor/
#     and verifies its SHA-256). Output: ~/Downloads/NTFS-Komi-Installer.dmg
./build-pkg.sh

# 2b. Or build just the app + a simple drag-to-Applications DMG (installs the app too):
#     Output: ~/Downloads/NTFS-Komi.dmg
./build.sh
```

Everything is ad-hoc signed (`codesign --sign -`).

### ntfs-3g and the patch

The bundled ntfs-3g binaries are built from <https://github.com/macos-fuse-t/ntfs-3g> at commit
`f0e5cb0274e30334dd03aefb4fd5a14c239e6756` (ntfs-3g 2022.10.3). Two binaries are built:

- `ntfs-3g` – unmodified, used by the root helper for the NFS/SMB backends.
- `ntfs-3g-user` – same source with one change in `src/ntfs-3g.c` (around line 4449): the check
  `if (getuid() && ctx->blkdev)` becomes `if (0 && getuid() && ctx->blkdev)`, which disables
  ntfs-3g's refusal to open a block device as an unprivileged user. This is needed because the
  FUSE-T FSKit backend runs ntfs-3g as the logged-in user. The helper first checks the volume
  (`ntfs-3g.probe --readwrite`) and hands the device to that user. The patch is in
  [`patches/ntfs-3g-user-unprivileged-blockdev.patch`](patches/ntfs-3g-user-unprivileged-blockdev.patch).

Both are configured with
`--prefix=/usr/local --with-fuse=external --disable-crypto --disable-library --disable-mount-helper --disable-ldconfig`.
`scripts/build-ntfs3g.sh` clones the fork, checks out that commit, builds both variants and installs
them under `~/.local/share/ntfs-fuse`.

### Repository layout

| Path | Purpose |
| --- | --- |
| `Sources/NTFSKomi/NTFSKomiApp.swift` | Menu-bar app |
| `Info.plist` | App bundle info |
| `helper/ntfskomi-helper` | Root helper (validates every argument) |
| `install-privileged.sh` | Manual install/uninstall of the helper and sudoers rule |
| `pkg/` | Installer package scripts, read-me and logo assets |
| `build-pkg.sh` | Builds the installer .pkg and the release DMG |
| `build.sh` | Builds the app and a simple drag-install DMG |
| `scripts/build-ntfs3g.sh` | Builds ntfs-3g and ntfs-3g-user |
| `patches/` | ntfs-3g patch |
| `tools/` | Icon generator and a small volume-info tool |

## Security notes

- The installer (or `install-privileged.sh`) installs a **root-owned helper** in
  `/usr/local/libexec/ntfskomi/` together with the ntfs-3g binaries.
- It adds `/etc/sudoers.d/ntfskomi`, which allows running **only specific helper subcommands**
  without a password: `ntfskomi-helper ping`, `probe`, `prepare`, `release`, `mount` and `unmount`.
  The helper validates every argument (device names must match `/dev/diskNsM`, volume names are
  checked, unmount only accepts NTFS/FUSE-T mounts under `/Volumes`).
- The app and binaries are ad-hoc signed and not notarized, so macOS Gatekeeper warnings on first
  launch are expected. You can inspect all scripts in this repository before installing.
- Installer log: `/var/log/ntfskomi-install.log`. App log: `~/Library/Logs/NTFSKomi.log`.

## Disclaimer

This software is provided **"as is", without warranty of any kind**. Writing to file systems with
third-party drivers always carries some risk of data loss or corruption. **Back up your data** before
using it, and eject drives safely.

## License

NTFS Komi is free software, licensed under the **GNU General Public License, version 2 or (at your
option) any later version** (GPL-2.0-or-later). See [LICENSE](LICENSE).

Copyright (C) 2026 komkomi

## Credits

- [ntfs-3g](https://github.com/tuxera/ntfs-3g) by Tuxera and the NTFS-3G contributors (GPL-2.0-or-later).
  The macOS/FUSE-T port is maintained at [macos-fuse-t/ntfs-3g](https://github.com/macos-fuse-t/ntfs-3g).
- [FUSE-T](https://github.com/macos-fuse-t/fuse-t) – user-space FUSE implementation for macOS with an
  FSKit backend. The installer DMG redistributes the official FUSE-T installer unchanged.
