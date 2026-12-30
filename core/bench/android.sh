#!/bin/bash
# Builds programs of this package for an Android phone into .build/phone, with the libraries they need, as Android/shared/build.sh
# does: android.sh [program ...], or else the bench.
# With a phone connected, this then runs it there. It starts no app and changes no settings:
#   adb push core/bench/.build/phone core/fixtures /data/local/tmp/core-bench/
#   adb shell 'cd /data/local/tmp/core-bench/phone && chmod +x core-bench notes-bench && TMPDIR=. LD_LIBRARY_PATH=. ./core-bench ../fixtures' > swift-phone.json
#   adb shell rm -r /data/local/tmp/core-bench
set -euo pipefail
cd "$(dirname "$0")"
version=$(sed -n 's/^version=//p' ../../Android/shared/build.sh)
toolchain=~/Library/Developer/Toolchains/$version.xctoolchain
[ -d "$toolchain" ] || toolchain=/Library/Developer/Toolchains/$version.xctoolchain
export TOOLCHAINS=$(plutil -extract CFBundleIdentifier raw "$toolchain/Info.plist")
ndk=$(ls -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/ndk/30.0.16248370/toolchains/llvm/prebuilt/darwin-x86_64)
target=aarch64-unknown-linux-android34
queue=("$@")
[ $# -gt 0 ] || queue=(core-bench notes-bench)
../build.sh android
for name in "${queue[@]}"; do "$toolchain/usr/bin/swift" build -c release --product "$name" --swift-sdk $target --scratch-path .build/android; done

out=.build/phone
runtime=$(dirname "$(find ~/Library/org.swift.swiftpm/swift-sdks/${version}_android.artifactbundle -path '*aarch64*' -name libswiftCore.so | head -1)")
rm -rf "$out"; mkdir -p "$out"
for name in "${queue[@]}"; do cp "$(find .build/android/ -name "$name" -type f -path '*elease*' | head -1)" "$out/"; done
while [ ${#queue[@]} -gt 0 ]; do
    file=${queue[0]}; queue=("${queue[@]:1}")
    for next in $("$ndk/bin/llvm-readelf" -d "$out/$file" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'); do
        [ -e "$out/$next" ] && continue
        if [ -e "$runtime/$next" ]; then cp "$runtime/$next" "$out/"
        elif [ -e "../build/android/$next" ]; then cp "../build/android/$next" "$out/"
        elif [ "$next" = libc++_shared.so ]; then cp "$ndk/sysroot/usr/lib/aarch64-linux-android/$next" "$out/"
        else continue; fi  # Android has the rest.
        queue+=("$next")
    done
done
du -sh "$out"
