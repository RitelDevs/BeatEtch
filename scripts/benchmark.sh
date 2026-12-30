#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sdk.sh
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
src="$PWD"
options=(-O -whole-module-optimization -parse-as-library)
if [[ $# -gt 0 ]]; then
    ref="$(git rev-parse --verify --end-of-options "$1^{commit}")"
    git archive "$ref" Sources | tar -xf - -C "$work"
    src="$work"
    echo "Sources: $ref"
fi
if [[ ! -f "$src/Sources/StudioApp/IndexedChart.swift" ]]; then options+=(-D LINEAR); fi
target="$(uname -m)-apple-macosx14.0"
xcrun swiftc -target "$target" -O -whole-module-optimization -parse-as-library -emit-library -static \
    -emit-module -module-name StudioCore -emit-module-path "$work/StudioCore.swiftmodule" \
    "$src"/Sources/StudioCore/*.swift -o "$work/libStudioCore.a"
files=()
for file in "$src"/Sources/StudioApp/*.swift; do
    if [[ "${file##*/}" != Application.swift ]]; then files+=("$file"); fi
done
xcrun swiftc -target "$target" "${options[@]}" \
    -I "$work" -L "$work" -lStudioCore "${files[@]}" scripts/benchmark.swift -o "$work/benchmark"
"$work/benchmark" "$work"
