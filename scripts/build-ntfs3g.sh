#!/bin/bash
# Build ntfs-3g (FUSE-T fork) for NTFS Komi and install it, as your normal user,
# into "$HOME/.local/share/ntfs-fuse" - where build.sh and build-pkg.sh pick it up.
#
# Produces:
#   bin/ntfs-3g         unmodified upstream build (used by the root helper)
#   bin/ntfs-3g-user    patched build that lets a normal user mount a block device
#                       through FUSE-T FSKit (see patches/ntfs-3g-user-unprivileged-blockdev.patch)
#   usr/local/bin/ntfs-3g.probe
#
# Requirements: Xcode Command Line Tools, FUSE-T installed (provides the fuse
# headers and libfuse-t), and Homebrew autoconf, automake, libtool, pkg-config:
#   brew install autoconf automake libtool pkg-config
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
REPO="https://github.com/macos-fuse-t/ntfs-3g.git"
COMMIT="f0e5cb0274e30334dd03aefb4fd5a14c239e6756"
PATCH="$ROOT/patches/ntfs-3g-user-unprivileged-blockdev.patch"
WORK="$ROOT/build/ntfs-3g"
PREFIX="$HOME/.local/share/ntfs-fuse"

if [ "$(id -u)" = 0 ]; then echo "Do not run this as root / with sudo."; exit 1; fi
[ -e /usr/local/lib/libfuse-t.dylib ] || { echo "FUSE-T not found. Install it first: brew install --cask fuse-t"; exit 1; }

# FUSE-T's headers/library are in /usr/local; Homebrew tools may be in /opt/homebrew.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
for t in git autoreconf make gcc pkg-config; do
  command -v "$t" >/dev/null || { echo "missing tool: $t"; exit 1; }
done

rm -rf "$WORK"; mkdir -p "$WORK" "$PREFIX/bin"
git clone -q "$REPO" "$WORK/source"
git -C "$WORK/source" checkout -q "$COMMIT"
cp -R "$WORK/source" "$WORK/source-user"
git -C "$WORK/source-user" apply "$PATCH"

CONF="--prefix=/usr/local --with-fuse=external --disable-crypto --disable-library --disable-mount-helper --disable-ldconfig"

# 1) unmodified build -> ntfs-3g, ntfs-3g.probe (and ntfsprogs, installed under $PREFIX/usr/local)
cd "$WORK/source"
autoreconf --install --force >/dev/null
./configure $CONF >/dev/null
make -j"$(sysctl -n hw.ncpu)" >/dev/null
make install DESTDIR="$PREFIX" >/dev/null
cp src/ntfs-3g "$PREFIX/bin/ntfs-3g"

# 2) patched build -> ntfs-3g-user
cd "$WORK/source-user"
autoreconf --install --force >/dev/null
./configure $CONF >/dev/null
make -j"$(sysctl -n hw.ncpu)" >/dev/null
cp src/ntfs-3g "$PREFIX/bin/ntfs-3g-user"

chmod 755 "$PREFIX/bin/ntfs-3g" "$PREFIX/bin/ntfs-3g-user"
echo "ntfs-3g binaries installed in $PREFIX:"
ls -l "$PREFIX/bin/ntfs-3g" "$PREFIX/bin/ntfs-3g-user" "$PREFIX/usr/local/bin/ntfs-3g.probe"
