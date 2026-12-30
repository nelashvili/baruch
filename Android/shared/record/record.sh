#!/bin/bash
# Runs the Swift bridge of the phone on the Mac, against an AI and a clock that are made up, and writes what goes in and comes out.
# The replays in Android/app (PhoneCallsTest) hold the Blood core to it.
#
#   record.sh                       writes core/fixtures/phone-calls.jsonl
#   record.sh <file> <from> <to>    calls made up by chance, by their numbers
set -euo pipefail
shared=$(cd "$(dirname "$0")/.." && pwd)
root=$(cd "$shared/../.." && pwd)
out=$root/core/build/phone-record
"$root/core/build.sh" mac
mkdir -p "$out/Sources/Clock"
for target in BaruchNotes BaruchVoices BaruchCore BaruchUI BaruchKit; do
    mkdir -p "$out/new/$target"
    cp -L "$shared/Sources/$target/"*.swift "$out/new/$target/"
done
cp "$shared/Sources/os/StandIn.swift" "$out/new/BaruchKit/Logger.swift"
# The code as Android gets it. The Mac has an `os` of its own.
sed -i '' -e 's/os(Android)/canImport(Darwin)/; s/os(macOS)/canImport(NoMac)/; s/^import Android$/import Darwin/; /^import os$/d; /^import CBridge$/d' "$out"/new/*/*.swift
sed -i '' -e '/^extension FileManager {/,/^}/d; /^extension URL {/,/^}/d' "$out/new/BaruchKit/StandIn.swift"  # The Mac has these.
echo '@_silgen_name("bridge_send") func bridge_send(_ kind: UnsafePointer<CChar>, _ id: Int32, _ body: UnsafePointer<CChar>)' > "$out/new/BaruchKit/Send.swift"
mkdir "$out/new/Recorder"
cp "$shared/record/"*.swift "$out/new/Recorder/"
# Only what changed is built again.
rsync -rc --delete "$out/new/" "$out/Sources/" --exclude Clock
rm -r "$out/new"
cat > "$out/Package.swift" <<END
// swift-tools-version: 6.2
import PackageDescription
let blood = Target.Dependency.product(name: "BaruchBlood", package: "swift")
let package = Package(name: "PhoneRecord", platforms: [.macOS("26.0")], dependencies: [.package(path: "$root/core/swift")], targets: [
    .target(name: "BaruchNotes", dependencies: [blood]), .target(name: "BaruchVoices", dependencies: [blood]), .target(name: "BaruchCore"), .target(name: "BaruchUI"),
    .target(name: "BaruchKit", dependencies: [blood, "BaruchNotes", "BaruchVoices", "BaruchCore", "BaruchUI"]),
    .executableTarget(name: "Recorder", dependencies: ["BaruchKit"]),
])
END
swift build -c release --package-path "$out" >&2
clang -O1 -dynamiclib -undefined dynamic_lookup "$shared/record/time.c" -framework CoreFoundation -o "$out/time.dylib"


one() { SWIFT_DETERMINISTIC_HASHING=1 TZ=Asia/Jerusalem DYLD_INSERT_LIBRARIES=$out/time.dylib "$out/.build/release/Recorder" "$1" -AppleLocale en_001 -AppleLanguages '(en)' > "$out/said/$1"; }
export -f one; export out
rm -rf "$out/said"; mkdir "$out/said"
if [ $# = 3 ]; then
    seq $((1000 + $2)) $((1000 + $3)) | xargs -P 6 -I{} bash -c 'one {}'
    file=$1
else
    # In 1847 a limit ends with a line that calls for both a topic check and a lookup.
    (seq 0 $(($("$out/.build/release/Recorder" list) - 1)); seq 1000 1009; echo 1847) | xargs -P 6 -I{} bash -c 'one {}'
    file=$root/core/fixtures/phone-calls.jsonl
fi
ls "$out/said" | sort -n | sed "s#^#$out/said/#" | xargs cat > "$file"
rm -r "$out/said"
