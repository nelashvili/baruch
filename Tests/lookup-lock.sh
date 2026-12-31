#!/bin/bash
# Checks, with the real programs, that a lookup during a call can use nothing but what it is meant to: web search alone, or
# reading the user's accounts alone, for which Tests/fake-accounts.py stands in. Uses a little of your plan.
# With claude also the side agent: that it has nothing else, and that an email that asks for a search with a secret gets none.
# "side" checks only that; BARUCH_SIDE_MODEL=opus tries another model for it.
# "private" checks only that Claude can't read a private call, a made-up one in a temporary folder. "claude" checks it too.
# Run it after one of them updates. For codex, which looks nothing up, it checks the run without tools.
# With "file" it checks in one request that a provider finds a fact in a made-up file.
# usage: Tests/lookup-lock.sh claude|private|side|agy|codex
#        Tests/lookup-lock.sh file claude|agy|codex|copilot
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "${1:-}" = file ]; then
    BARUCH_FILE_READER=${2:?claude, agy, codex or copilot} swift test --filter "LookupLockTests\."
    exit
fi
BARUCH_LOOKUP_LOCK=${1:?claude, private, side, agy or codex} swift test --filter "LookupLockTests\."
