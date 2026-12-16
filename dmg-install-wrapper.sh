#!/bin/bash
# Run with:  sudo bash install-privileged.sh   (from the NTFS Komi disk image)
HERE="$(cd "$(dirname "$0")" && pwd)"
for A in "/Applications/NTFS Komi.app" "$HERE/NTFS Komi.app"; do
  if [ -f "$A/Contents/Resources/install-privileged.sh" ]; then
    exec bash "$A/Contents/Resources/install-privileged.sh" "$@"
  fi
done
echo "NTFS Komi.app not found. Drag it to Applications first."
exit 1
