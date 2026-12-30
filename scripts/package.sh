#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh
work="$(mktemp -d dist/.package.XXXXXX)"
trap 'rm -rf "$work"' EXIT
name="BeatEtch-$(uname -m)"
mkdir "$work/image"
ditto --norsrc dist/BeatEtch.app "$work/image/BeatEtch.app"
codesign --verify --deep --strict "$work/image/BeatEtch.app"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -format UDZO -volname BeatEtch -srcfolder "$work/image" "$work/$name.dmg"
hdiutil verify -quiet "$work/$name.dmg"
ditto -c -k --norsrc --keepParent "$work/image/BeatEtch.app" "$work/$name.zip"
unzip -tq "$work/$name.zip"
mv "$work/$name.dmg" "$work/$name.zip" dist/
echo "Built dist/$name.dmg and dist/$name.zip"
