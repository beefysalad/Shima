#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
bin="$(swift build --show-bin-path)"
out="$PWD/.build/email-renders"
mkdir -p "$out"
objects=()
if [[ -f "$bin/ShimaCore.o" ]]; then
    objects+=("$bin/ShimaCore.o")
else
    shopt -s nullglob
    objects+=("$bin"/ShimaCore.build/*.o)
fi
sources=()
for source in Sources/Shima/*.swift; do
    [[ "$source" == "Sources/Shima/main.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -parse-as-library -I "$bin" "${sources[@]}" scripts/render-email.swift "${objects[@]}" -o "$out/render"
"$out/render" "$out"
