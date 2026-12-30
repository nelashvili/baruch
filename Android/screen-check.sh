#!/bin/bash
# Checks in the debug app that a search, an open call and its tab are still there after going back and turning the phone.
#   ANDROID_SERIAL=emulator-5580 Android/screen-check.sh
# Only for an emulator: it installs the debug app, and replaces the calls and choices in it.
set -euo pipefail
cd "$(dirname "$0")"
adb=${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb
case ${ANDROID_SERIAL:-} in emulator-*) export ANDROID_SERIAL ;; *) echo "Name an emulator in ANDROID_SERIAL, such as emulator-5580." >&2; exit 1 ;; esac
app=com.elashvili.baruch call=A0A0A0A0-0000-4000-8000-000000000001
./gradlew --offline -q assembleDebug
"$adb" install -r -t app/build/outputs/apk/debug/app-debug.apk >/dev/null

shell() { "$adb" shell "$@" </dev/null; }
put() { "$adb" shell "run-as $app sh -c 'mkdir -p files/calls shared_prefs; cat > $1'"; }
turn() { shell settings put system user_rotation "$1"; sleep 3; }
seen() { shell uiautomator dump /sdcard/screen.xml >/dev/null; "$adb" exec-out cat /sdcard/screen.xml </dev/null; }
tap() {
    local at; at=$(seen | python3 -c '
import re, sys
nodes = re.findall(r"<node [^>]*>", sys.stdin.read())
node = next((n for n in nodes if re.search(r"(?:text|content-desc)=\"" + re.escape(sys.argv[1]) + "\"", n)), None) or sys.exit("There is no " + sys.argv[1])
a, b, c, d = map(int, re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node).groups()); print((a + c) // 2, (b + d) // 2)' "$1")
    shell input tap $at; sleep 1
}
failed=0
has() { if seen | grep -qF "$2"; then echo "ok    $1"; else echo "FAIL  $1"; failed=1; fi; }
trap 'shell settings put system user_rotation 0; shell am force-stop $app' EXIT

shell am force-stop $app; shell run-as $app rm -rf files/calls
put files/calls/$call.json < ../Tests/stand-in/earlier.json
echo '<map><boolean name="wasReady" value="true"/><boolean name="hasBegun" value="true"/></map>' | put shared_prefs/choices.xml
shell settings put system accelerometer_rotation 0; turn 0
shell am start -W -n $app/.MainActivity >/dev/null; sleep 3
shell input swipe 540 1700 540 700 300; sleep 1
tap "Search calls"; shell input text discount; sleep 1; shell input keyevent BACK; sleep 1
for time in first second; do
    tap "Norwind sync"; has "the call opens a $time time" 'text="Decisions"'
    shell input keyevent BACK; sleep 1; has "the search is still there" 'text="discount"'
done
tap "Norwind sync"; tap Transcript; turn 1
if seen | grep -qF 'text="Decisions"'; then echo "FAIL  the transcript stays when the phone is turned"; failed=1; else echo "ok    the transcript stays when the phone is turned"; fi
exit $failed
