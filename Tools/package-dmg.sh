#!/bin/bash
# Build a read-only drag-to-Applications disk image without mounting a volume.
set -euo pipefail

if [[ $# != 2 || ! -f "$1" || "$2" != *.dmg || -d "$2" ]]; then
    echo "Usage: $0 path/to/DirtyShot.zip path/to/DirtyShot.dmg" >&2
    exit 2
fi

stage="$(mktemp -d "${TMPDIR:-/tmp}/dirtyshot-dmg.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/extracted" "$stage/volume"
/usr/bin/ditto -x -k "$1" "$stage/extracted"
app="$stage/extracted/DirtyShot.app"
[[ -d "$app" && ! -L "$app" && -x "$app/Contents/MacOS/DirtyShot" ]]
/usr/bin/codesign --verify --deep --strict "$app"
mv "$app" "$stage/volume/"
ln -s /Applications "$stage/volume/Applications"

# makehybrid writes HFS+ directly, so the builder needs no disk device access.
/usr/bin/hdiutil makehybrid -quiet -hfs -hfs-volume-name DirtyShot -o "$stage/raw.dmg" "$stage/volume"
/usr/bin/hdiutil convert -quiet "$stage/raw.dmg" -format UDZO -o "$stage/DirtyShot.dmg"
/usr/bin/hdiutil verify "$stage/DirtyShot.dmg"
/usr/bin/hdiutil convert -quiet "$stage/DirtyShot.dmg" -format UDTO -o "$stage/check.cdr"
cmp "$stage/raw.dmg" "$stage/check.cdr"
mv "$stage/DirtyShot.dmg" "$2"
printf 'Created %s\n' "$2"
