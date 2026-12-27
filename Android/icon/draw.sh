#!/bin/bash
# Draws Baruch's icons for Android from the Mac app's own drawing (Sources/BaruchUI/BaruchMark.swift). Run it when that changes.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
# The drawing up to the menu bar's part, which needs the rest of the app.
sed '/^\/\/\/ Template image for the menu bar/,$d' ../../Sources/BaruchUI/BaruchMark.swift | sed 's/^private enum ReedArt/enum ReedArt/; s/private var stroke/var stroke/; s/private var pen/var pen/; s/private func gradient/func gradient/' > "$work/Mark.swift"
cp draw.swift "$work/main.swift"
swiftc -parse-as-library -o "$work/draw" "$work/Mark.swift" "$work/main.swift"
"$work/draw" ../app/src/main/res
