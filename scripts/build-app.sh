#!/bin/zsh
# Builds DocShelf.app into ./build. Usage: scripts/build-app.sh [debug|release] [--open|--install]
#   --install  copies the app to /Applications and launches it from there
# Environment (used by CI):
#   DOCSHELF_VERSION  CFBundleShortVersionString (default 0.1.0)
#   DOCSHELF_BUILD    CFBundleVersion (default 1)
#   DOCSHELF_ARCHS    e.g. "arm64 x86_64" for a universal binary (needs full Xcode; default: this Mac's arch)
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
APP="build/DocShelf.app"
VERSION="${DOCSHELF_VERSION:-0.1.0}"
BUILD_NUMBER="${DOCSHELF_BUILD:-1}"

ARCH_ARGS=()
for arch in ${=DOCSHELF_ARCHS:-}; do ARCH_ARGS+=(--arch "$arch"); done

swift build -c "$CONFIG" "${ARCH_ARGS[@]}"
BIN="$(swift build -c "$CONFIG" "${ARCH_ARGS[@]}" --show-bin-path)/DocShelf"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/DocShelf"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>DocShelf</string>
    <key>CFBundleDisplayName</key><string>DocShelf</string>
    <key>CFBundleIdentifier</key><string>local.docshelf</string>
    <key>CFBundleExecutable</key><string>DocShelf</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# Ad-hoc signature so macOS runs it locally without Gatekeeper prompts.
codesign --force --deep --sign - "$APP" >/dev/null
echo "Built $APP ($VERSION, $(lipo -archs "$APP/Contents/MacOS/DocShelf"))"

if [[ "${2:-}" == "--install" ]]; then
    pkill -x DocShelf 2>/dev/null || true
    rm -rf /Applications/DocShelf.app
    cp -R "$APP" /Applications/DocShelf.app
    echo "Installed /Applications/DocShelf.app"
    open /Applications/DocShelf.app
elif [[ "${2:-}" == "--open" ]]; then
    open "$APP"
fi
exit 0
