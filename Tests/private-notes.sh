#!/bin/bash
# Writes the notes of made-up calls with the model on this Mac, and prints them with their times. Read them: nothing here judges them.
# usage: Tests/private-notes.sh <model.gguf>|apple <talk.txt> ...    each line of a talk is "[10:00:05] Them (Dana): Hello"
# Run core/build.sh mac and ./llama-server.sh first. It takes about 5 GB of memory, so close what is large.
set -euo pipefail
model=${1:?a model file, or apple}; shift
talks=""
for talk in "$@"; do talks+="$(cd "$(dirname "$talk")" && pwd)/$(basename "$talk")"$'\n'; done
[ "$model" != apple ] || model=""
cd "$(dirname "$0")/.."
! pgrep -x llama-server > /dev/null || { echo "A llama-server is running already."; exit 1; }
BARUCH_PRIVATE_MODEL=$model BARUCH_PRIVATE_SERVER=$PWD/.build/llama/llama-server BARUCH_PRIVATE_TALKS=$talks swift test --no-parallel --filter 'PrivateNotesCheck/'
! pgrep -x llama-server > /dev/null || { echo "FAIL  the server was left behind"; exit 1; }
