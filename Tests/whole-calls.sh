#!/bin/bash
# Runs whole made-up calls through the Mac app's own code (MadeUpCalls.swift), with stand-ins for the AI programs (stand-in/program.py), and
# checks what was asked, shown and saved. With private as the program all of them are there, and none may be started. The sound is made with `say` and only goes to files: nothing is heard, recorded or sent.
#   Tests/whole-calls.sh [<talk>:<program> ...]    such as english:claude. Without any: all three with claude, and English with the others and private.
# Run core/build.sh mac first. Each takes about two and a half minutes. What was recorded, and pictures, stay in build/whole-calls/mac/.
set -euo pipefail
cd "$(dirname "$0")/.."
runs=("$@"); [ $# -gt 0 ] || runs=(english:claude hebrew:claude mixed:claude english:codex english:agy english:copilot english:private)
swift build --build-tests 2>&1 | grep -E "error|warning: unre|Compiling|Build" | tail -3
failed=0
for run in "${runs[@]}"; do
    talk=${run%%:*} program=${run##*:}
    folder=$PWD/build/whole-calls/mac/$talk-$program
    rm -rf "build/whole-calls/mac/${talk:?}-${program:?}"
    mkdir -p "$folder/Calls" "$folder/copilot-home"
    echo "== $talk with $program"
    cp Tests/stand-in/offer.txt "$folder/"; cp Tests/stand-in/earlier.json "$folder/Calls/A0A0A0A0-0000-4000-8000-000000000001.json"
    if [ "$program" = private ]; then
        for name in claude codex agy copilot; do cp Tests/stand-in/program.py "$folder/$name"; done
        touch "$folder/requests.jsonl"; saves=PrivateCalls
    else cp Tests/stand-in/program.py "$folder/$program"; saves=Calls; fi
    echo '{"lastLoggedInUser":{"host":"https://github.com","login":"made-up"}}' > "$folder/copilot-home/config.json"
    python3 Tests/stand-in/sound.py "Tests/stand-in/$talk.json" Tests/stand-in/kinds.json "$folder"
    BARUCH_MADE_UP_CALL=$folder BARUCH_MADE_UP_PROGRAM=$program swift test --skip-build --filter 'MadeUpCalls/' > "$folder/test.log" 2>&1 || { echo "FAIL  the call itself:"; grep -E "error:|✘|recorded an issue" "$folder/test.log" | head; failed=1; }
    saved=$(ls "$folder/$saves" | grep -v ^A0A0 | head -1)
    python3 Tests/stand-in/check.py "$folder/talk.json" "$folder/requests.jsonl" "$folder/news.txt" "$folder/$saves/$saved" "$program" || failed=1
done
exit $failed
