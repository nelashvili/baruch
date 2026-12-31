#!/usr/bin/env python3
"""What must hold beside ../Tests/stand-in/check.py: check-private.py <talk.json> <requests.jsonl> <local requests.jsonl> <news.txt> <saved call.json>

A private call is never given to the AI, neither while it goes on nor in a later call (stand-in/earlier-private.json is always there).
"""
import json, sys

talk, saved = (json.load(open(sys.argv[i])) for i in (1, 5))
requests, local = ([json.loads(line) for line in open(sys.argv[i]) if line.strip()] for i in (2, 3))
news = [line.rstrip("\n").split(" ", 2) for line in open(sys.argv[4]) if line.strip()]
expects = talk["expects"]
bad = 0


def check(name, holds, why=""):
    global bad
    print(("ok    " if holds else "FAIL  ") + name + ("" if holds else f": {why}"))
    bad += not holds


asked = [r for r in requests if "prompt" in r]
check("no earlier private call got to the AI", "PRIVOTTER" not in json.dumps(requests))
if expects.get("private"):
    check("nothing that was said in private got to the AI", "PRIVHERON" not in json.dumps(requests))
    begin = next(float(line[2]) for line in news if line[1] == "start")
    # From the moment the user said so. Not a second of leeway: from then on the app itself holds back what isn't sent yet.
    since = float(next(line[2] for line in news if line[1] == "madePrivate")) if "privateAfter" in expects else begin
    late = [(r["kind"], round(r["at"] - since, 3)) for r in asked if r["at"] > since]
    check("the AI was asked nothing from when it was private" if "privateAfter" in expects else "the AI was asked nothing: 0 requests", not late, late)
    for kind, least in expects["local"].items(): check(f"the phone wrote its {kind} notes", sum(r["kind"] == kind for r in local) >= least, [r["kind"] for r in local])
    given = "\n".join(r["prompt"] for r in local if r["kind"] == "part" or len(local) == 1)
    said = [line["text"] for line in talk["lines"]] + [line["text"] for line in saved["transcript"]]
    missing = [text[:40] for text in said if text.strip() not in given]
    check("every line was given to the phone", not missing, missing)
    check("the saved call is marked", saved.get("isPrivate") is True)
    lives = [json.loads(line[2]) for line in news if line[1] == "live" and float(line[0]) > expects.get("privateAfter", 0) + 1]
    check("nothing but the transcript was on the screen", not any(l["answers"] or l["lookups"] or l["notes"]["summary"] or l.get("briefing") for l in lives if l.get("isPrivate")) and any(l.get("isPrivate") for l in lives))
    order = [line[1] for line in news if line[1] in ("done", "notesWritten")]
    check("the call was over before its notes came", order[:2] == ["done", "notesWritten"], order)
else: check("the model on the phone was asked nothing", not local, len(local))
sys.exit(bool(bad))
