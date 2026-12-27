#!/bin/bash
# Waits for the next call on the phone, in any app, and records it with probe.sh: at most 2 minutes, or until it ends.
#   ./probe-next-call.sh [MINUTES TO WAIT]
set -euo pipefail
cd "$(dirname "$0")"
ADB="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb"
owner() { "$ADB" shell "dumpsys audio 2>/dev/null" | grep -m1 -o 'mAudioModeOwner:.*mMode=[0-9]*, mPid=[0-9]*' | sed -E 's/.*mMode=([0-9]+), mPid=([0-9]+)/\1 \2/' || true; }
in_call() { [ "${1:-0}" = 2 ] || [ "${1:-0}" = 3 ]; }
deadline=$((SECONDS + ${1:-20} * 60))
while read -r mode pid < <(owner) || true; ! in_call "${mode:-0}"; do
  [ $SECONDS -lt $deadline ] || { echo "No call came."; exit 2; }
  sleep 2
done
app=$("$ADB" shell "ps -o NAME= -p $pid" | tr -d '\r ' | tr 'A-Z._:' 'a-z---' )
[ "$mode" = 2 ] && app=phone
echo "A call began in ${app:-unknown} (mode $mode)"
name="${app:-unknown}-$(date +%H%M%S)"
( while sleep 3; read -r now _ < <(owner) || true; in_call "${now:-0}"; do :; done; "$ADB" shell "touch /data/local/tmp/baruch/calls/$name/stop" ) &
watcher=$!
./probe.sh "$name" 120
kill $watcher 2>/dev/null || true
