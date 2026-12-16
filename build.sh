#!/bin/bash
# Build NTFS Komi.app (ad-hoc signed), install it, and make ~/Downloads/NTFS-Komi.dmg
set -e
cd "$(dirname "$0")"
OUT=build/NTFSKomi.app
NT="$HOME/.local/share/ntfs-fuse"
rm -rf build; mkdir -p $OUT/Contents/MacOS $OUT/Contents/Resources/helper $OUT/Contents/Resources/bin
swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macos14.0 Sources/NTFSKomi/*.swift -o $OUT/Contents/MacOS/NTFSKomi
cp Info.plist $OUT/Contents/Info.plist
cp install-privileged.sh $OUT/Contents/Resources/install-privileged.sh
cp helper/ntfskomi-helper $OUT/Contents/Resources/helper/ntfskomi-helper
cp "$NT/bin/ntfs-3g" $OUT/Contents/Resources/bin/ntfs-3g
cp "$NT/usr/local/bin/ntfs-3g.probe" $OUT/Contents/Resources/bin/ntfs-3g.probe
cp "$NT/bin/ntfs-3g-user" $OUT/Contents/Resources/bin/ntfs-3g-user
chmod +x $OUT/Contents/Resources/install-privileged.sh $OUT/Contents/Resources/helper/ntfskomi-helper
codesign --force --sign - $OUT/Contents/Resources/bin/ntfs-3g $OUT/Contents/Resources/bin/ntfs-3g.probe $OUT/Contents/Resources/bin/ntfs-3g-user
codesign --force --deep --sign - $OUT
codesign --verify --deep --strict $OUT
DEST=/Applications
[ -w /Applications ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
pkill -x NTFSKomi 2>/dev/null || true
rm -rf "$DEST/NTFS Komi.app"
cp -R $OUT "$DEST/NTFS Komi.app"
echo "installed: $DEST/NTFS Komi.app"
# DMG
STAGE=build/dmg
rm -rf $STAGE; mkdir -p $STAGE
cp -R $OUT "$STAGE/NTFS Komi.app"
ln -s /Applications $STAGE/Applications
cp dmg-install-wrapper.sh $STAGE/install-privileged.sh
cp DMG-README.txt $STAGE/README.txt
mkdir -p "$HOME/Downloads"
rm -f "$HOME/Downloads/NTFS-Komi.dmg"
hdiutil create -volname "NTFS Komi" -srcfolder $STAGE -ov -format UDZO "$HOME/Downloads/NTFS-Komi.dmg" >/dev/null
echo "dmg: $HOME/Downloads/NTFS-Komi.dmg"
