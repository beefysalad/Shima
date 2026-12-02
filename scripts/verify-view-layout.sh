#!/usr/bin/env bash
# Render actual views into an in-memory cacheDisplay bitmap. No window is shown.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
bin="$(swift build --show-bin-path)"
out="$PWD/.build/view-layout-regression"
mkdir -p "$out"
cp Sources/Shima/Resources/*.png "$out/"
objects=()
if [[ -f "$bin/ShimaCore.o" ]]; then
    objects+=("$bin/ShimaCore.o")
else
    shopt -s nullglob
    objects+=("$bin"/ShimaCore.build/*.o)
    [[ ${#objects[@]} -gt 0 ]] || { echo "Cannot find built ShimaCore objects" >&2; exit 1; }
fi
# Compile the app views with their service dependencies, excluding the executable entry point.
sources=()
for source in Sources/Shima/*.swift; do
    [[ "$source" == "Sources/Shima/main.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -parse-as-library -I "$bin" "${sources[@]}" \
    scripts/view-layout-check.swift "${objects[@]}" -o "$out/check"
"$out/check" "$@"
