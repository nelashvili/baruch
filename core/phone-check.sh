#!/bin/bash
# Runs the recorded cases of what is in Blood on the phone that is connected, and says whether they come out the same there.
#   core/phone-check.sh          builds, runs and prints. ANDROID_SERIAL chooses one of several phones.
#   core/phone-check.sh build    only builds
# It is a command-line program in a folder of its own under /data/local/tmp, which is deleted afterwards. It installs nothing,
# opens nothing and touches no app.
set -euo pipefail
core=$(cd "$(dirname "$0")" && pwd)
"$core/bench/android.sh" phone-check
[ "${1:-}" != build ] || exit 0

adb=${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb
if [ -z "${ANDROID_SERIAL:-}" ]; then
    phones=$("$adb" devices | awk '$2 == "device" {print $1}')
    [ "$(echo "$phones" | grep -c .)" = 1 ] || { echo "Connect one phone with USB debugging on, or name it in ANDROID_SERIAL. Now: ${phones:-none}" >&2; exit 1; }
    export ANDROID_SERIAL=$phones
fi
folder=$("$adb" shell mktemp -d /data/local/tmp/baruch-core.XXXXXX)
case $folder in /data/local/tmp/baruch-core.*) ;; *) echo "No folder on the phone: $folder" >&2; exit 1 ;; esac
trap '"$adb" shell rm -r "$folder"' EXIT
"$adb" push "$core/bench/.build/phone/." "$core/fixtures/question-detector.jsonl" "$core/fixtures/voice-groups.jsonl" "$folder/" >&2
echo "$("$adb" shell getprop ro.product.model), Android $("$adb" shell getprop ro.build.version.release)"
"$adb" shell "cd $folder && chmod +x phone-check && LD_LIBRARY_PATH=. ./phone-check ."
