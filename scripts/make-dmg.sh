#!/bin/zsh
# Builds a release DocShelf.app and packs it into build/DocShelf.dmg (drag-to-Applications layout).
# Usage: scripts/make-dmg.sh
set -euo pipefail

cd "$(dirname "$0")/.."
scripts/build-app.sh release

DMG="build/DocShelf.dmg"
STAGING="$(mktemp -d)/DocShelf"
mkdir -p "$STAGING"
cp -R build/DocShelf.app "$STAGING/"
ln -s /Applications "$STAGING/Applications"

rm -f "$DMG"
# `diskutil image` replaces the deprecated `hdiutil create` on macOS 26+; older systems (e.g. CI) fall back.
if diskutil image create from --help >/dev/null 2>&1; then
    diskutil image create from --format UDZO --volumeName "DocShelf" "$STAGING" "$DMG" >/dev/null
else
    hdiutil create -volname "DocShelf" -srcfolder "$STAGING" -ov -format UDZO -fs HFS+ "$DMG" >/dev/null
fi
rm -rf "$(dirname "$STAGING")"

echo "Built $DMG ($(du -h "$DMG" | cut -f1))"
