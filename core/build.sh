#!/bin/bash
# Builds the Blood core. The compiler stays in core/.toolchain, which git ignores. Its caches can't: Blood refuses to
# keep them inside a checkout, so they are in ~/Library/Caches/baruch-core, which can be deleted at any time.
#
#   core/build.sh            the Mac library, the Android library and the headers, in core/build
#   core/build.sh mac        only the Mac one (android: only the Android one)
#   core/build.sh test       the core's own tests
#   core/build.sh blood ...  any other command of the pinned compiler
set -euo pipefail

version=0.0.27
# From SHA256SUMS.txt of the release. Change both together, in a commit of their own.
sha256=cc95dee3f8a31e936fe7514a99278d6b0498cbb72079a117b37cb08515e1ce2a
ndk=30.0.16248370

core=$(cd "$(dirname "$0")" && pwd)
tools=$core/.toolchain
home=$tools/blood-$version
out=$core/build
cd "$core/blood"

[ "$(uname -sm)" = "Darwin arm64" ] || { echo "The core is built on an Apple silicon Mac." >&2; exit 1; }

if [ ! -x "$home/blood" ]; then
    mkdir -p "$tools"
    part=$(mktemp -d "$tools/download.XXXXXX")
    trap 'chmod -R u+w "$part"; rm -rf "$part"' EXIT
    archive=blood-$version-macos-arm64.tar.gz
    curl -fsSL "https://github.com/anomalyco/blood/releases/download/v$version/$archive" -o "$part/$archive"
    echo "$sha256  $part/$archive" | shasum -a 256 -c - >&2
    mkdir "$part/blood"
    tar -xzf "$part/$archive" -C "$part/blood"
    mv "$part/blood" "$home"
fi

caches=$HOME/Library/Caches/baruch-core
export BLOOD_CACHE_DIR=$caches/store BLOOD_PKG_CACHE=$caches/packages BLOOD_CACHE_MAX_GB=2 BLOOD_TOOLCHAIN_AUTO=0
blood=$home/blood

mac() {
    mkdir -p "$out/mac"
    "$blood" build baruch_core --release --emit staticlib --rt-prefix baruch_core \
        --emit-header "$out/mac/baruch_core.h" -o "$out/mac/libbaruch_core.a"
}

android() {
    mkdir -p "$out/android"
    ANDROID_NDK_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}/ndk/$ndk \
        "$blood" build baruch_core --release --target android-arm64 --emit cdylib --rt-prefix baruch_core \
        --emit-header "$out/android/baruch_core.h" -o "$out/android/libbaruch_core.so"
}

# Mix-ups that must not compile. The first line of each file in core/refused says what the compiler has to call it.
refused() {
    local file want said failed=0
    part=$(mktemp -d)  # Not local: the trap runs after this is over.
    trap 'rm -rf "$part"' EXIT
    mkdir "$part/src"
    cp package.blood package.lock "$part"
    cp src/*.blood "$part/src"
    rm "$part"/src/*_tests.blood
    for file in "$core"/refused/*.blood; do
        cp "$file" "$part/src/attempt.blood"
        want=$(sed -n '1s#^// ##p' "$file")
        said=$(cd "$part" && "$blood" check 2>&1) && said=compiles
        case $said in *"$want"*) ;; *) echo "FAIL $(basename "$file"), which should be $want: $said" >&2; failed=1 ;; esac
    done
    [ $failed = 0 ] || return 1
    echo "ok core/refused: $(ls "$core/refused" | wc -l | tr -d ' ') cases"
}

case ${1:-all} in
    all) mac; android ;;
    mac) mac ;;
    android) android ;;
    test) shift; "$blood" test "$@"; [ $# -gt 0 ] || refused ;;
    blood) shift; "$blood" "$@" ;;
    *) sed -n '2,9p' "$0" >&2; exit 2 ;;
esac
