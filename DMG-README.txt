NTFS Komi - read/write NTFS drives on macOS (personal use, GPL ntfs-3g + FUSE-T)

1. Install FUSE-T once (Terminal):   brew install macos-fuse-t/homebrew-cask/fuse-t
2. Drag "NTFS Komi.app" to Applications. The first time, right-click it > Open (it is ad-hoc signed, not notarized).
3. One-time admin setup (Terminal, asks for your password):
     sudo bash "/Volumes/NTFS Komi/install-privileged.sh"
   (Or use the menu item "Copy install command" in the app.)
4. Menu bar drive icon > your drive > "Mount writable". Always "Eject safely" before unplugging.
   Remove the helper later with:  sudo bash install-privileged.sh --uninstall
