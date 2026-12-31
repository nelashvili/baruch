#!/bin/bash
# Builds build/Baruch.app. A stable signature keeps macOS permissions between builds.
# SIGN_IDENTITY chooses the certificate; VERSION and BUILD set the version. release.sh makes the one to publish.
set -euo pipefail
cd "$(dirname "$0")"
swift_flags=()
[ -z "${RELEASE:-}" ] || swift_flags=(-Xswiftc -DPUBLISHED)
core/build.sh mac
swift build -c release ${swift_flags[@]+"${swift_flags[@]}"} --product Baruch
swift build -c release ${swift_flags[@]+"${swift_flags[@]}"} --product baruch-mcp
./whisper-server.sh
./llama-server.sh
app=build/Baruch.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Licenses"
cp .build/release/Baruch .build/release/baruch-mcp .build/whisper/whisper-server .build/llama/llama-server "$app/Contents/MacOS/"
cp App/Info.plist "$app/Contents/"
cp App/AppIcon.icns "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/Licenses/Baruch.txt"
cp .build/whisper/LICENSE "$app/Contents/Resources/Licenses/whisper.cpp.txt"
cp .build/llama/LICENSE "$app/Contents/Resources/Licenses/llama.cpp.txt"
cp .build/llama/LICENSES-more "$app/Contents/Resources/Licenses/llama.cpp-ThirdParty.txt"
fluid=.build/checkouts/FluidAudio
cp "$fluid/LICENSE" "$app/Contents/Resources/Licenses/FluidAudio.txt"
cp -R "$fluid/ThirdPartyLicenses" "$app/Contents/Resources/Licenses/FluidAudio-ThirdParty"
cp core/build/mac/licenses/LICENSE "$app/Contents/Resources/Licenses/Blood.txt"
cp core/build/mac/licenses/THIRD-PARTY-NOTICES.md "$app/Contents/Resources/Licenses/Blood-ThirdParty.txt"
cp core/build/mac/licenses/UNICODE-LICENSE.txt "$app/Contents/Resources/Licenses/Blood-Unicode.txt"
chmod -R u+w "$app"
# Names of Swift's own that only a debugger needs: half of its size.
strip -rSTx "$app/Contents/MacOS/baruch-mcp"
[ -z "${VERSION:-}" ] || plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"
[ -z "${BUILD:-}" ] || plutil -replace CFBundleVersion -string "$BUILD" "$app/Contents/Info.plist"
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
# Hardened as in a release, so what it forbids shows up here first. Only a release needs Apple's timestamp.
timestamp=--timestamp=none
[ -z "${RELEASE:-}" ] || timestamp=--timestamp
# What is inside is signed first, since the app's signature covers it.
for server in whisper-server llama-server; do
    codesign --force --options runtime "$timestamp" --identifier "com.elashvili.baruch.$server" --sign "${identity:--}" "$app/Contents/MacOS/$server"
done
codesign --force --options runtime "$timestamp" --identifier com.elashvili.baruch.mcp --sign "${identity:--}" "$app/Contents/MacOS/baruch-mcp"
codesign --force --options runtime "$timestamp" --entitlements App/Baruch.entitlements --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
echo "Built $PWD/$app"
