#!/bin/bash
# Makes build/Baruch-<version>.apk, signed for other phones: Android/release.sh 0.1
# Also makes build/Baruch-<version>-update.apk, the same file for Baruch's own updates. Put both on the GitHub release, with their
# names unchanged: without the second, nobody is updated. ../downloads.sh counts them apart. If the release has no DMG, don't let
# GitHub mark it as the latest (gh release create --latest=false): the README sends Mac users there.
# With CALLS_IN_SWIFT=1 before it, calls run in Swift again, the way back from the Blood core (../core/phone.md). That needs what shared/build.sh does.
# Publishes nothing. Needs, once, in Terminal:
# - a key: keytool -genkeypair -keystore ~/.baruch-android.p12 -storetype PKCS12 -alias baruch -keyalg RSA -keysize 4096 -validity 10000 -dname CN=Baruch
# - its password in the keychain: security add-generic-password -a "$USER" -s baruch-android-key -w
# Keep a copy of both somewhere safe. An app signed with another key can't update this one.
# - the app's name and this key registered in the Play Console or the Android Developer Console, or phones will refuse it.
set -euo pipefail
cd "$(dirname "$0")"
version="${1:-}"
[[ "$version" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || { echo "usage: Android/release.sh <version>, such as 0.1" >&2; exit 2; }
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first, so the release matches a commit." >&2; exit 1; }
key="${ANDROID_KEY:-$HOME/.baruch-android.p12}"
[ -f "$key" ] || { echo "There is no key at $key. See the top of this file." >&2; exit 1; }
KEY_PASSWORD="$(security find-generic-password -s baruch-android-key -w)" || { echo "The key's password isn't in the keychain. See the top of this file." >&2; exit 1; }
export KEY_PASSWORD
export JAVA_HOME="${JAVA_HOME:-$(brew --prefix openjdk@21)/libexec/openjdk.jdk/Contents/Home}"
signer="${ANDROID_HOME:-$HOME/Library/Android/sdk}/build-tools/36.0.0/apksigner"

./speech/fetch.sh
back=()
if [ -n "${CALLS_IN_SWIFT:-}" ]; then ./shared/build.sh; back=(-PcallsInSwift); fi
./gradlew --console=plain testDebugUnitTest assembleRelease ${back[@]+"${back[@]}"} -PappVersion="$version" -PappBuild="$(git rev-list --count HEAD)"
apk="../build/Baruch-$version.apk"
mkdir -p ../build
"$signer" sign --ks "$key" --ks-key-alias baruch --ks-pass env:KEY_PASSWORD --out "$apk" app/build/outputs/apk/release/app-release-unsigned.apk
rm -f "$apk.idsig"
"$signer" verify --print-certs "$apk" | grep -i 'SHA-256 digest' | head -1
cp "$apk" "../build/Baruch-$version-update.apk"
echo "Ready: $(cd ../build && pwd)/Baruch-$version.apk and Baruch-$version-update.apk"
