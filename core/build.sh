#!/bin/bash
# Builds the Blood core. The compiler stays in core/.toolchain, which git ignores. Its caches can't: Blood refuses to
# keep them inside a checkout, so they are in ~/Library/Caches/baruch-core, which can be deleted at any time.
#
#   core/build.sh            the Mac library, the Android library and the headers, in core/build
#   core/build.sh mac        only the Mac one (android: only the Android one)
#   core/build.sh test       the core's own tests
#   core/build.sh check ...  core-check from core/swift, which holds the core to the Swift it is ported from (no words: all but random, which takes minutes)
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

# mac [folder in core/build]
mac() {
    local folder=$out/${1:-mac}
    mkdir -p "$folder/new"
    "$blood" build baruch_core --release --emit staticlib --rt-prefix baruch_core \
        --emit-header "$folder/new/baruch_core.h" -o "$folder/new/libbaruch_core.a"
    # Swift only links again when the header is newer, and shouldn't when nothing changed.
    if ! cmp -s "$folder/new/libbaruch_core.a" "$folder/libbaruch_core.a" || ! cmp -s "$folder/new/baruch_core.h" "$folder/baruch_core.h"; then
        mv "$folder/new/libbaruch_core.a" "$folder/new/baruch_core.h" "$folder/"
    fi
    rm -r "$folder/new"
    # For the app that it goes into.
    mkdir -p "$folder/licenses"
    cp "$home/LICENSE" "$home/THIRD-PARTY-NOTICES.md" "$home/UNICODE-LICENSE.txt" "$folder/licenses/"
}

android() {
    mkdir -p "$out/android"
    ANDROID_NDK_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}/ndk/$ndk \
        "$blood" build baruch_core --release --target android-arm64 --emit cdylib --rt-prefix baruch_core \
        --emit-header "$out/android/baruch_core.h" -o "$out/android/libbaruch_core.so"
}

# A copy of the package without its tests in $part, to add a file to.
copy() {
    part=$(mktemp -d)  # Not local: the trap runs after this is over.
    trap 'rm -rf "$part"' EXIT
    mkdir "$part/src"
    cp package.blood package.lock "$part"
    cp src/*.blood "$part/src"
    rm "$part"/src/*_tests.blood
}

check() {
    local what
    copy
    cp "$core/traps/traps.blood" "$part/src"
    (cd "$part" && mac mac-traps)
    export BARUCH_CORE=mac-traps
    swift build -c release --package-path "$core/swift" >&2
    if [ $# -gt 0 ]; then "$core/swift/.build/release/core-check" "$@"; return; fi
    for what in "fixtures $core/fixtures" clips live trap flows; do "$core/swift/.build/release/core-check" $what; done
}

# Mix-ups that must not compile. The first line of each file in core/refused says what the compiler has to call it.
refused() {
    local file want said failed=0
    copy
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
    package) cd "$BLOOD_PACKAGE"; mac "$2" ;;  # For Android/core/host.sh: a changed copy of the core.
    android) android ;;
    test) shift; "$blood" test "$@"; [ $# -gt 0 ] || refused ;;
    check) shift; check "$@" ;;
    blood) shift; "$blood" "$@" ;;
    *) sed -n '2,10p' "$core/build.sh" >&2; exit 2 ;;
esac
