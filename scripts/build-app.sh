#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sdk.sh
mkdir -p dist
tmp="$(mktemp -d dist/.build-studio.XXXXXX)"
trap 'rm -rf "$tmp"' EXIT
target="$(uname -m)-apple-macosx14.0"
name="BeatEtch"
app="$tmp/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun swiftc -target "$target" -O -whole-module-optimization -parse-as-library \
    -emit-library -static -emit-module -module-name StudioCore -emit-module-path "$tmp/StudioCore.swiftmodule" \
    Sources/StudioCore/*.swift -o "$tmp/libStudioCore.a"
xcrun swiftc -target "$target" -O -whole-module-optimization -parse-as-library -I "$tmp" -L "$tmp" \
    -lStudioCore Sources/StudioApp/*.swift -o "$app/Contents/MacOS/$name"
cp packaging/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
xcrun swiftc -target "$target" -I "$tmp" -L "$tmp" -lStudioCore scripts/make-icon.swift -o "$tmp/make-icon"
"$tmp/make-icon" "$tmp/$name.iconset"
iconutil -c icns "$tmp/$name.iconset" -o "$app/Contents/Resources/$name.icns"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ -e "dist/$name.app" ]]; then mv "dist/$name.app" "$tmp/previous.app"; fi
mv "$app" "dist/$name.app"
echo "Built dist/$name.app"
