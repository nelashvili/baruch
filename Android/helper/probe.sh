#!/bin/bash
# Records a call from the sources in SOURCES, to see which ones hear each side ("uplink downlink", or also mic, mic-comm, playback). Start it once the call is connected.
#   ./probe.sh NAME [SECONDS]     such as: ./probe.sh whatsapp 45
# The recordings go to build/calls/NAME on this Mac and are removed from the phone.
set -euo pipefail
cd "$(dirname "$0")"
name="${1:?Give the test a name, such as whatsapp}"; seconds="${2:-45}"
[[ "$name" =~ ^[a-z0-9-]+$ && "$seconds" =~ ^[0-9]+$ ]] || { echo "Use small letters, digits and - in the name, and whole seconds."; exit 1; }
ADB="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb"
at=/data/local/tmp/baruch
[ -f build/helper.jar ] || ./build.sh
"$ADB" shell "mkdir -p $at" && "$ADB" push -q build/helper.jar $at/
trap '"$ADB" shell "rm -rf $at/calls"' EXIT
"$ADB" shell "dumpsys audio | grep -m1 -E 'Actual mode|mMode'; dumpsys audio | grep -m3 -iE 'Devices: |communication device'" || true
"$ADB" shell "CLASSPATH=$at/helper.jar app_process / com.elashvili.baruch.helper.Probe $at/calls/$name $seconds ${SOURCES:-uplink downlink}"
mkdir -p build/calls && rm -rf "build/calls/$name" && "$ADB" pull -q "$at/calls/$name" build/calls/
echo "Saved in $PWD/build/calls/$name"
