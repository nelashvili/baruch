#!/bin/bash
# Builds the helper that runs as adb's shell on the phone: build/helper.jar
set -euo pipefail
cd "$(dirname "$0")"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export JAVA_HOME="${JAVA_HOME:-$(brew --prefix openjdk@21)/libexec/openjdk.jdk/Contents/Home}"
export PATH="$JAVA_HOME/bin:$PATH"
PLATFORM="$SDK/platforms/android-36/android.jar"
rm -rf build && mkdir -p build/classes
javac -nowarn -source 17 -target 17 -classpath "$PLATFORM" -d build/classes $(find src -name '*.java')
"$SDK/build-tools/36.0.0/d8" --min-api 34 --lib "$PLATFORM" --output build/helper.jar $(find build/classes -name '*.class')
echo "Built Android/helper/build/helper.jar"
