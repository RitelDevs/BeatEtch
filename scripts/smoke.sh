#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sdk.sh
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
target="$(uname -m)-apple-macosx14.0"
xcrun swiftc -target "$target" -parse-as-library -emit-library -static -emit-module -module-name StudioCore \
    -emit-module-path "$tmp/StudioCore.swiftmodule" Sources/StudioCore/*.swift -o "$tmp/libStudioCore.a"
xcrun swiftc -target "$target" -parse-as-library -I "$tmp" -L "$tmp" -lStudioCore \
    Sources/StudioApp/Studio.swift Sources/StudioApp/IndexedChart.swift Sources/StudioApp/NoteMonitor.swift scripts/smoke.swift -o "$tmp/smoke"
out="${1:-dist/Examples}"
if [[ -e "$out/Pulse Study.tbstudio" || -e "$out/Pulse Study.pez" || -e "$out/夜航.tbstudio" || -e "$out/夜航.pez" ]]; then
    mkdir -p "$out"
    out="$(mktemp -d "$out/run.XXXXXX")"
fi
"$tmp/smoke" "$out"
/usr/bin/unzip -tq "$out/Pulse Study.pez"
/usr/bin/unzip -tq "$out/夜航.pez"
echo "Examples: $out"
