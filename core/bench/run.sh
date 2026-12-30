#!/bin/bash
# Measures the shared Swift on this Mac and writes swift-mac.json. Takes a few minutes; best with little else running.
# usage: core/bench/run.sh [--runs 5] [--quiet-load 4]
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
.build/release/core-bench ../fixtures "$@" \
    machine="$(sysctl -n machdep.cpu.brand_string), $(($(sysctl -n hw.memsize) >> 30)) GB" \
    os="macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion))" \
    swift="$(swift --version 2>/dev/null | sed -n 's/.*\(Swift version [^ ]* ([^ ]*\).*/\1)/p' | head -1)" \
    commit="$(git merge-base HEAD origin/main | cut -c1-7)" \
    date="$(date +%F)" > swift-mac.json.new
mv swift-mac.json.new swift-mac.json
