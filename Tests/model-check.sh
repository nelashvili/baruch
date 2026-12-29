#!/bin/bash
# Checks, with the real program, that each model Baruch offers writes live notes about a made-up call. One short request for each model.
# Run it before a new model is offered.
# usage: Tests/model-check.sh claude|codex|agy|copilot [model,model...]
set -euo pipefail
cd "$(dirname "$0")/.."
BARUCH_MODELS_PROVIDER=${1:?claude, codex, agy or copilot} BARUCH_MODELS=${2:-} swift test --filter "ModelCheck\."
