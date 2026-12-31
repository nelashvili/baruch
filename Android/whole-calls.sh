#!/bin/bash
# Plays made-up calls in the debug app with a stand-in for Claude (StandIn.kt), and checks what was asked, shown and saved. Nothing gets to
# Anthropic, and nothing is said aloud. The private ones, private and halfway, have a stand-in for the model on the phone too.
#   ANDROID_SERIAL=emulator-5580 Android/whole-calls.sh [english|hebrew|mixed|private|halfway ...]    all five without a name, each one to two minutes
# Only for an emulator: it installs the debug app, replaces the calls in it, and cuts the network meanwhile.
# What was recorded, and screenshots, stay in build/whole-calls/android/.
set -euo pipefail
cd "$(dirname "$0")"
adb=${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb
case ${ANDROID_SERIAL:-} in emulator-*) export ANDROID_SERIAL ;; *) echo "Name an emulator in ANDROID_SERIAL, such as emulator-5580." >&2; exit 1 ;; esac
app=com.elashvili.baruch stand=../Tests/stand-in out=../build/whole-calls/android
talks=("$@"); [ $# -gt 0 ] || talks=(english hebrew mixed private halfway)
# Those of the phone alone are beside this.
talk_file() { if [ -f "$stand/$1.json" ]; then echo "$stand/$1.json"; else echo "stand-in/$1.json"; fi; }
mkdir -p "$out"
./gradlew --offline -q assembleDebug
"$adb" install -r -t app/build/outputs/apk/debug/app-debug.apk >/dev/null
"$adb" shell pm grant $app android.permission.POST_NOTIFICATIONS
"$adb" shell svc wifi disable; "$adb" shell svc data disable

put() { "$adb" shell "run-as $app sh -c 'cat > files/$1'"; }
get() { "$adb" exec-out run-as $app cat "files/$1"; }
start() { "$adb" shell am force-stop $app; "$adb" shell am start -W -n $app/.TalkActivity >/dev/null; }
finish() {
    # Without a talk and with an empty key, the stand-in is out of use again.
    "$adb" shell run-as $app rm -f files/talk.json files/offer.txt; printf '' | put test-key
    start; sleep 2; "$adb" shell am force-stop $app; "$adb" shell svc wifi enable; "$adb" shell svc data enable
}
trap finish EXIT

failed=0
for talk in "${talks[@]}"; do
    echo "== $talk: $(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["about"])' "$(talk_file "$talk")")"
    "$adb" shell am force-stop $app
    "$adb" shell run-as $app rm -rf files/calls files/talk-news.txt files/stand-in.jsonl files/stand-in-local.jsonl; "$adb" shell run-as $app mkdir files/calls
    put calls/A0A0A0A0-0000-4000-8000-000000000001.json < $stand/earlier.json
    put calls/A0A0A0A0-0000-4000-8000-000000000003.json < stand-in/earlier-private.json
    put offer.txt < $stand/offer.txt
    python3 -c 'import json, sys; talk = json.load(open(sys.argv[1])); talk["kinds"] = json.load(open(sys.argv[2])); print(json.dumps(talk))' "$(talk_file "$talk")" $stand/kinds.json | put talk.json
    printf stand-in | put test-key
    "$adb" shell am broadcast -n $app/.CheckReceiver --es do shots --ez hide false >/dev/null
    start
    seconds=0; most=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["end"] + 90)' "$(talk_file "$talk")")
    until get talk-news.txt | grep -q '^[0-9.]* over'; do
        [ $seconds -lt "$most" ] || { echo "FAIL  the call didn't end"; break; }
        sleep 5; seconds=$((seconds + 5))
        [ $((seconds % 10)) != 0 ] || "$adb" exec-out screencap -p > "$out/$talk-$(printf %03d $seconds).png"
    done
    get talk-news.txt > "$out/$talk-news.txt"; get stand-in.jsonl > "$out/$talk-requests.jsonl"
    "$adb" exec-out "run-as $app sh -c 'cat files/stand-in-local.jsonl 2>/dev/null'" > "$out/$talk-local.jsonl" || true
    call=$("$adb" shell run-as $app ls files/calls | tr -d '\r' | grep -v ^A0A0 | head -1)
    get "calls/$call" > "$out/$talk-saved.json"
    python3 $stand/check.py "$(talk_file "$talk")" "$out/$talk-requests.jsonl" "$out/$talk-news.txt" "$out/$talk-saved.json" || failed=1
    stand-in/check-private.py "$(talk_file "$talk")" "$out/$talk-requests.jsonl" "$out/$talk-local.jsonl" "$out/$talk-news.txt" "$out/$talk-saved.json" || failed=1
done
exit $failed
