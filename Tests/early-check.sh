#!/bin/bash
# Compares, for each recognizer, the text of a clip begun at its first short pause with the text of the whole clip.
# Run it before turning on the early start for a recognizer. Where the pauses have noise, nothing is
# begun early. usage: Tests/early-check.sh <folder with recordings, named language-anything.wav>
set -euo pipefail
cd "$(dirname "$0")/.."
BARUCH_EARLY_SOUND=$(realpath "${1:?a folder with recordings}") swift test --filter "EarlyTextCheck\."
