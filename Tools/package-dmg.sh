#!/bin/bash
# Build a read-only drag-to-Applications disk image and check the delivered app.
set -euo pipefail

if [[ $# != 2 || ! -f "$1" || "$2" != *.dmg || -d "$2" ]]; then
    echo "Usage: $0 path/to/DirtyShot.zip path/to/DirtyShot.dmg" >&2
    exit 2
fi

stage="$(mktemp -d "${TMPDIR:-/tmp}/dirtyshot-dmg.XXXXXXXX")"
mounted=false
cleanup() {
    if [[ "$mounted" == true ]]; then
        /usr/bin/hdiutil detach -quiet "$stage/mount" || return
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
mkdir "$stage/extracted" "$stage/volume"
/usr/bin/ditto -x -k "$1" "$stage/extracted"
app="$stage/extracted/DirtyShot.app"
[[ -d "$app" && ! -L "$app" && -x "$app/Contents/MacOS/DirtyShot" ]]
/usr/bin/codesign --verify --deep --strict "$app"
mv "$app" "$stage/volume/"
ln -s /Applications "$stage/volume/Applications"

# makehybrid adds FinderInfo to sealed resources. Use a normal HFS+ image
# and validate the app copied from the finished disk, not just the input ZIP.
mkdir "$stage/mount" "$stage/installed"
for attempt in 1 2 3; do
    if /usr/bin/hdiutil create -quiet -fs HFS+ -volname DirtyShot -format UDZO -ov \
        -srcfolder "$stage/volume" "$stage/DirtyShot.dmg"; then
        break
    fi
    [[ $attempt -lt 3 ]] || exit 1
    sleep "$attempt"
done
/usr/bin/hdiutil verify "$stage/DirtyShot.dmg"
/usr/bin/hdiutil attach -quiet -readonly -nobrowse -noautoopen \
    -mountpoint "$stage/mount" "$stage/DirtyShot.dmg"
mounted=true
[[ "$(readlink "$stage/mount/Applications")" == /Applications ]]
installed="$stage/installed/DirtyShot.app"
/usr/bin/ditto "$stage/mount/DirtyShot.app" "$installed"
/usr/bin/codesign --verify --deep --strict "$installed"
cmp "$stage/volume/DirtyShot.app/Contents/MacOS/DirtyShot" "$installed/Contents/MacOS/DirtyShot"
/usr/bin/hdiutil detach -quiet "$stage/mount"
mounted=false
mv "$stage/DirtyShot.dmg" "$2"
printf 'Created %s\n' "$2"
