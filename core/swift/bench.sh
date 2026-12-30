#!/bin/bash
# Times the Blood core next to the Swift it is ported from, on this Mac, and writes core/bench/blood-mac.json.
#   core/swift/bench.sh <folder with the recorded cases> [runs]
# About a minute in all. Run core/build.sh mac first.
set -euo pipefail

swift=$(cd "$(dirname "$0")" && pwd)
result=$swift/../bench/blood-mac.json
cases=$(cd "$1" && pwd)
runs=${2:-3}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

swift build -c release --package-path "$swift" >&2
check=$swift/.build/release/core-check
for ((i = 0; i < runs; i++)); do
    "$check" bench "$cases" >> "$work/runs"
    for language in swift blood; do "$check" cold $language >> "$work/cold.$language"; done
done
"$check" memory "$cases" > "$work/memory"

python3 -I - "$work" "$swift/.." > "$result" <<'PYTHON'
import json, statistics, subprocess, sys, time
work, core = sys.argv[1:]
def read(name): return [json.loads(line) for line in open(f"{work}/{name}")]
def said(*command): return subprocess.run(command, capture_output=True, text=True, cwd=core).stdout.strip()
def spread(values): return {"median": round(statistics.median(values), 2), "least": round(min(values), 2), "most": round(max(values), 2)}
def process(language):
    began = time.perf_counter()
    said(f"{core}/swift/.build/release/core-check", "cold", language)
    return (time.perf_counter() - began) * 1000
runs, result = read("runs"), {}
for key in runs[0]["micros"]:
    part, language = key.split(".")
    result.setdefault(part, {})[language] = {"callsPerRun": runs[0]["micros"][key]["calls"]} | {
        what: spread([run["micros"][key][what] for run in runs]) for what in ("median", "p99", "max", "mean")}
print(json.dumps({
    "about": "Microseconds per call from Swift, both languages in one process, release builds. Each figure is taken in every run; median, least and most are over the runs.",
    "base": said("git", "merge-base", "HEAD", "origin/main")[:7],
    "blood": "0.0.27",
    "mac": said("sysctl", "-n", "machdep.cpu.brand_string") + ", macOS " + said("sw_vers", "-productVersion"),
    "swift": said("swift", "--version").splitlines()[0],
    "runs": len(runs),
    "loadAverages": [round(run["load"], 1) for run in runs],
    "micros": result,
    "firstCallMicros": {language: {what: spread([run[what] for run in read(f"cold.{language}")]) for what in ("first", "second")} for language in ("swift", "blood")},
    "firstCallMemoryKB": {language: spread([run["memoryKB"] for run in read(f"cold.{language}")]) for language in ("swift", "blood")},
    "startToFirstAnswerMillis": {language: spread([process(language) for _ in runs]) for language in ("swift", "blood")},
    "growthKBOver20000Calls": read("memory")[0],
}, indent=2))
PYTHON
cat "$result"
