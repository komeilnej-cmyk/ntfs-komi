#!/bin/bash
# NTFS Komi - one-time privileged install.
#   sudo bash install-privileged.sh              install / update
#   sudo bash install-privileged.sh --uninstall  remove
set -e
if [ "$(id -u)" != 0 ]; then echo "Run with sudo"; exit 1; fi
D=/usr/local/libexec/ntfskomi
if [ "$1" = "--uninstall" ]; then
  rm -f /etc/sudoers.d/ntfskomi
  rm -rf "$D"
  echo "NTFS Komi privileged helper removed"; exit 0
fi
U="$SUDO_USER"
if [ -z "$U" ] || [ "$U" = root ]; then echo "Run via sudo from your normal user"; exit 1; fi
H=$(dscl . -read "/Users/$U" NFSHomeDirectory | awk '{print $2}')
SRC="$(cd "$(dirname "$0")" && pwd)"
NTFS_BIN="$SRC/bin/ntfs-3g"
PROBE_BIN="$SRC/bin/ntfs-3g.probe"
USER_BIN="$SRC/bin/ntfs-3g-user"
if [ ! -f "$NTFS_BIN" ]; then
  NTFS_BIN="$H/.local/share/ntfs-fuse/bin/ntfs-3g"
  PROBE_BIN="$H/.local/share/ntfs-fuse/usr/local/bin/ntfs-3g.probe"
  USER_BIN="$H/.local/share/ntfs-fuse/bin/ntfs-3g-user"
fi
for f in "$NTFS_BIN" "$PROBE_BIN" "$USER_BIN" "$SRC/helper/ntfskomi-helper"; do
  [ -f "$f" ] || { echo "missing: $f"; exit 1; }
done
if [ ! -e /usr/local/lib/libfuse-t.dylib ]; then
  echo "WARNING: FUSE-T is not installed. As your normal user run:  brew install macos-fuse-t/homebrew-cask/fuse-t"
fi
grep -q '^#includedir.*sudoers.d' /etc/sudoers || echo "WARNING: /etc/sudoers has no includedir for sudoers.d"
mkdir -p /usr/local/libexec
install -d -o root -g wheel -m 755 "$D"
install -o root -g wheel -m 755 "$NTFS_BIN" "$D/ntfs-3g"
install -o root -g wheel -m 755 "$PROBE_BIN" "$D/ntfs-3g.probe"
install -o root -g wheel -m 755 "$USER_BIN" "$D/ntfs-3g-user"
install -o root -g wheel -m 755 "$SRC/helper/ntfskomi-helper" "$D/ntfskomi-helper"
codesign --force --sign - "$D/ntfs-3g" "$D/ntfs-3g.probe" "$D/ntfs-3g-user"
TMP=$(mktemp)
cat > "$TMP" <<EOF
$U ALL=(root) NOPASSWD: $D/ntfskomi-helper ping, $D/ntfskomi-helper probe *, $D/ntfskomi-helper prepare *, $D/ntfskomi-helper release *, $D/ntfskomi-helper mount *, $D/ntfskomi-helper unmount *
EOF
visudo -cf "$TMP"
install -o root -g wheel -m 440 "$TMP" /etc/sudoers.d/ntfskomi
rm -f "$TMP"
sudo -u "$U" /usr/bin/sudo -n "$D/ntfskomi-helper" ping && echo "NTFS Komi privileged helper installed OK"
