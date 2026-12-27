#!/bin/bash
# Builds build/fake-call.apk, an app that stands in for a call when testing.
set -euo pipefail
cd "$(dirname "$0")"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"; TOOLS="$SDK/build-tools/36.0.0"; PLATFORM="$SDK/platforms/android-36/android.jar"
export JAVA_HOME="${JAVA_HOME:-$(brew --prefix openjdk@21)/libexec/openjdk.jdk/Contents/Home}"; export PATH="$JAVA_HOME/bin:$PATH"
# A talk to play as the other side, if there is one: fake-call/build.sh TALK.WAV
rm -rf build && mkdir -p build/classes build/assets
[ $# = 0 ] || cp "$1" build/assets/talk.wav
javac -nowarn -source 17 -target 17 -classpath "$PLATFORM" -d build/classes $(find src -name '*.java')
"$TOOLS/d8" --min-api 34 --lib "$PLATFORM" --output build $(find build/classes -name '*.class')
"$TOOLS/aapt2" link --manifest AndroidManifest.xml -A build/assets -I "$PLATFORM" -o build/unsigned.apk
(cd build && zip -q unsigned.apk classes.dex)
"$TOOLS/zipalign" -f 4 build/unsigned.apk build/fake-call.apk
# A throwaway key: the app is only ever for this phone.
keytool -genkeypair -keystore build/key.jks -storepass android -alias key -keyalg RSA -validity 1000 -dname CN=test 2>/dev/null
"$TOOLS/apksigner" sign --ks build/key.jks --ks-pass pass:android build/fake-call.apk
echo "Built Android/fake-call/build/fake-call.apk"
