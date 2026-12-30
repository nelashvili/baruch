#!/bin/bash
# The way back, for ./gradlew -PcallsInSwift: the app itself has no Swift any more (core/phone.md).
# Builds the shared code for Android into third_party/swift/: the Blood core, the Swift that calls it, and the Swift libraries
# that needs. Run it again after changing core/blood, BaruchNotes or the bridge. Needs Swift from swift.org and its SDK for Android, both the version below, and the NDK.
set -euo pipefail
cd "$(dirname "$0")"
version=swift-6.4.4-RELEASE
toolchain=~/Library/Developer/Toolchains/$version.xctoolchain
[ -d "$toolchain" ] || toolchain=/Library/Developer/Toolchains/$version.xctoolchain
export TOOLCHAINS=$(plutil -extract CFBundleIdentifier raw "$toolchain/Info.plist")
ndk=$(ls -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/ndk/30.0.16248370/toolchains/llvm/prebuilt/darwin-x86_64)
core=../../core/build/android
../../core/build.sh android
"$toolchain/usr/bin/swift" build -c release --product BaruchBridge --swift-sdk aarch64-unknown-linux-android34

out=../third_party/swift/arm64-v8a
runtime=$(dirname "$(find ~/Library/org.swift.swiftpm/swift-sdks/${version}_android.artifactbundle -path '*aarch64*' -name libswiftCore.so | head -1)")
rm -rf "$out"; mkdir -p "$out"
cp "$(find .build/ -name libBaruchBridge.so -path '*elease*' | head -1)" "$out/"
# Everything it needs, and everything that needs.
queue=(libBaruchBridge.so)
while [ ${#queue[@]} -gt 0 ]; do
    file=${queue[0]}; queue=("${queue[@]:1}")
    for next in $("$ndk/bin/llvm-readelf" -d "$out/$file" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'); do
        [ -e "$out/$next" ] && continue
        if [ -e "$runtime/$next" ]; then cp "$runtime/$next" "$out/"
        elif [ -e "$core/$next" ]; then cp "$core/$next" "$out/"
        elif [ "$next" = libc++_shared.so ]; then cp "$ndk/sysroot/usr/lib/aarch64-linux-android/$next" "$out/"
        else continue; fi  # Android has the rest.
        queue+=("$next")
    done
done
[ -e "$out/libbaruch_core.so" ] || { echo "The bridge doesn't use the Blood core. Is it linked?" >&2; exit 1; }
du -sh "$out"
