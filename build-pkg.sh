#!/bin/bash
# Build "NTFS Komi Installer.pkg" (arm64) and ~/Downloads/NTFS-Komi-Installer.dmg. Does NOT touch /Applications or the installed helper.
set -e
cd "$(dirname "$0")"
V=1.1
FT_VER=1.2.9
FT_SHA=a1b893740ded8ea034f1acc522ded1144f4a567a1f416daef8c1441cf2662f7f
NT="$HOME/.local/share/ntfs-fuse"
O=build-pkg
rm -rf $O; mkdir -p $O/root/Applications $O/scripts $O/pkgs $O/res $O/dmg
APP="$O/root/Applications/NTFS Komi.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/helper" "$APP/Contents/Resources/bin"
swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macos14.0 Sources/NTFSKomi/*.swift -o "$APP/Contents/MacOS/NTFSKomi"
cp Info.plist "$APP/Contents/Info.plist"
# app icon / logo (generated once into pkg/logo)
if [ ! -f pkg/logo/AppIcon.icns ]; then
  mkdir -p pkg/logo/AppIcon.iconset
  swift tools/make-icon.swift pkg/logo
  for z in 16 32 128 256 512; do
    sips -z $z $z pkg/logo/icon_1024.png --out pkg/logo/AppIcon.iconset/icon_$((z))x$((z)).png >/dev/null
    sips -z $((z*2)) $((z*2)) pkg/logo/icon_1024.png --out pkg/logo/AppIcon.iconset/icon_$((z))x$((z))@2x.png >/dev/null
  done
  iconutil -c icns pkg/logo/AppIcon.iconset -o pkg/logo/AppIcon.icns
fi
cp pkg/logo/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
plutil -replace CFBundleIconFile -string AppIcon "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string $V "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string 2 "$APP/Contents/Info.plist"
cp install-privileged.sh "$APP/Contents/Resources/"
cp helper/ntfskomi-helper "$APP/Contents/Resources/helper/"
cp "$NT/bin/ntfs-3g" "$NT/bin/ntfs-3g-user" "$NT/usr/local/bin/ntfs-3g.probe" "$APP/Contents/Resources/bin/"
chmod 755 "$APP/Contents/Resources/install-privileged.sh" "$APP/Contents/Resources/helper/ntfskomi-helper" "$APP/Contents/Resources/bin/"*
codesign --force --sign - "$APP/Contents/Resources/bin/"*
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
mkdir -p vendor
FT="vendor/fuse-t-macos-installer-$FT_VER.pkg"
[ -f "$FT" ] || curl -fL -o "$FT" "https://github.com/macos-fuse-t/fuse-t/releases/download/$FT_VER/fuse-t-macos-installer-$FT_VER.pkg"
[ "$(shasum -a 256 "$FT" | awk '{print $1}')" = "$FT_SHA" ] || { echo "FUSE-T checksum mismatch"; exit 1; }
pkgutil --check-signature "$FT" | grep -q "Developer ID Installer" || { echo "FUSE-T signature check failed"; exit 1; }
cp "$FT" $O/scripts/
cp pkg/postinstall $O/scripts/postinstall; chmod 755 $O/scripts/postinstall
cp pkg/readme.html $O/res/readme.html
cp pkg/logo/background.png $O/res/background.png
export COPYFILE_DISABLE=1
xattr -cr $O/root $O/scripts $O/res
pkgbuild --analyze --root $O/root $O/comp.plist >/dev/null
plutil -replace 0.BundleIsRelocatable -bool NO $O/comp.plist
pkgbuild --root $O/root --component-plist $O/comp.plist --scripts $O/scripts --identifier com.komkomi.ntfskomi.pkg --version $V --install-location / $O/pkgs/NTFSKomi-app.pkg >/dev/null
productbuild --synthesize --package $O/pkgs/NTFSKomi-app.pkg $O/dist.xml >/dev/null
python3 - "$O/dist.xml" <<'PYEOF'
import sys,re
p=sys.argv[1]; s=open(p).read()
s=re.sub(r'<options[^>]*/>', '', s)
s=re.sub(r'(<installer-gui-script[^>]*>)', lambda m: m.group(1)+'\n    <title>NTFS Komi</title>\n    <readme file="readme.html"/>\n    <background file="background.png" alignment="bottomleft" scaling="none"/>\n    <background-darkAqua file="background.png" alignment="bottomleft" scaling="none"/>\n    <options customize="never" require-scripts="true" hostArchitectures="arm64"/>\n    <allowed-os-versions><os-version min="26.0"/></allowed-os-versions>', s, count=1)
open(p,"w").write(s)
PYEOF
productbuild --distribution $O/dist.xml --package-path $O/pkgs --resources $O/res "$O/NTFS Komi Installer.pkg" >/dev/null
cp "$O/NTFS Komi Installer.pkg" $O/dmg/
cat > "$O/dmg/Read Me.txt" <<'EOF'
NTFS Komi - read/write NTFS drives on Apple Silicon Macs (macOS 26+)

1. Double-click "NTFS Komi Installer.pkg".
   It is not notarized: if macOS blocks it, right-click it > Open,
   or go to System Settings > Privacy & Security and click "Open Anyway".
2. The installer installs NTFS Komi, FUSE-T (if needed) and the helper.
3. NTFS Komi opens a setup window. Turn on the "fuse-t" File System Extension
   (System Settings > General > Login Items & Extensions > By Category > File System Extensions).
4. Plug in your NTFS drive and use the drive icon in the menu bar.
   Always use "Eject safely" before unplugging. Turn off Windows Fast Startup.
EOF
cp pkg/logo/AppIcon.icns $O/dmg/.VolumeIcon.icns
rm -f "$HOME/Downloads/NTFS-Komi-Installer.dmg"
hdiutil create -volname "NTFS Komi Installer" -srcfolder $O/dmg -ov -format UDRW $O/rw.dmg >/dev/null 2>&1
MP=$(hdiutil attach -nobrowse -noautoopen $O/rw.dmg | awk -F'\t' '/Volumes/{print $NF}')
if command -v SetFile >/dev/null 2>&1; then SetFile -a C "$MP"; else echo "note: SetFile missing, DMG volume icon not set"; fi
hdiutil detach "$MP" >/dev/null
hdiutil convert $O/rw.dmg -format UDZO -o "$HOME/Downloads/NTFS-Komi-Installer.dmg" >/dev/null
rm -f $O/rw.dmg
echo "pkg: $O/NTFS Komi Installer.pkg"; echo "dmg: $HOME/Downloads/NTFS-Komi-Installer.dmg"
