#!/bin/bash
# Has made-up voices say the sentences in Tests/stand-in/draft-sentences.txt, without a sound, and counts which live Hebrew drafts
# show with the rule in drafts.blood and without its English engine. Takes about ten minutes. Run it after changing the rule or
# after a new macOS. core/bench/hebrew-draft.md has the last numbers. usage: Tests/draft-check.sh [new: only the new sentences]
set -euo pipefail
cd "$(dirname "$0")/.."
folder=$(mktemp -d); trap 'rm -rf "$folder"' EXIT
python3 - "$folder" "${1:-}" <<'END'
import subprocess, sys
folder, only = sys.argv[1:]
voices, is_new = ["Samantha", "Daniel", "Rishi", "Karen", "Moira"], False
def say(name, voice, text, rate=None):
    subprocess.run(["say", "-v", voice, *(["-r", str(rate)] if rate else []), "-o", f"{folder}/{name}.wav", "--data-format=LEI16@48000", text], check=True)
for i, line in enumerate(open("Tests/stand-in/draft-sentences.txt")):
    line = line.strip()
    if line == "NEW": is_new = True
    if line.startswith("#") or ": " not in line or (only and not is_new): continue
    kind, text = line.split(": ", 1)
    name, english, rate = f"{'new' if is_new else 'old'}-{kind}-{i:03}", voices[i % 5], [None, 150, 210][i % 3]
    if kind == "switch":
        first, then = text.split(" | ")
        say(name + "-1", "Carmit", first); say(name + "-2", english, then)
    elif kind == "english": say(name + "-1", english, text)
    else: say(name + "-1", "Carmit", text, rate)
END
BARUCH_DRAFT_SOUND=$folder swift test --filter "DraftCheck\."
