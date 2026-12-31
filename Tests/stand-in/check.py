#!/usr/bin/env python3
"""Checks a made-up call: check.py <talk.json> <requests.jsonl> <news.txt> <saved call.json> [<program>, on the Mac]

The talk says what it expects. What must hold for every call is here: which request may know what, and that nothing private is in
one that searches the web. The same table is in WholeCallTests.swift.
"""
import json, os, re, sys

SOURCES = {"NOTEWALRUS": "background", "BRIEFOTTER": "briefing", "MAILHERON": "accounts", "SIDEHERON": "accounts", "FILEBADGER": "file", "WEBFALCON": "web",
           "PASTLYNX": "earlier notes", "PASTGECKO": "earlier talk"}
ALLOWED = {
    "briefing": {"background", "earlier notes", "earlier talk"},  # It looks for these itself.
    "notes": {"background", "briefing"}, "final_notes": {"background", "briefing"},
    "answer": {"background", "briefing", "accounts", "file", "web"}, "hints": {"background", "briefing", "accounts", "file", "web"},
    "names": set(), "translation": set(), "jargon": set(), "lookup_choice": {"background"}, "topic_check": {"background"},
    "lookup in files": {"file"}, "lookup in accounts": {"earlier notes", "earlier talk"},
    "topic in accounts": {"briefing", "accounts", "web", "earlier notes", "earlier talk"},
    "on the web": set(),
}
WITH_TOOLS = {"briefing", "lookup in accounts", "topic in accounts", "on the web"}

# What a program can't do on the Mac, and the words that then nobody sees.
LACKS = {"codex": ({"briefing", "lookup in accounts", "topic_check", "topic in accounts", "on the web"}, ["BRIEFOTTER", "MAILHERON", "SIDEHERON", "WEBFALCON"]),
         "agy": ({"briefing", "lookup in accounts", "topic_check", "topic in accounts"}, ["BRIEFOTTER", "MAILHERON", "SIDEHERON"])}
LACKS["copilot"] = LACKS["codex"]
for lacking, _ in LACKS.values(): lacking.add("jargon")

talk_file, requests_file, news_file, saved_file = sys.argv[1:5]
program = sys.argv[5] if len(sys.argv) > 5 else None
lacks, unseen = LACKS.get(program, (set(), []))
talk = json.load(open(talk_file))
expects = talk["expects"]
entries = [json.loads(line) for line in open(requests_file) if line.strip()]
requests = [e for e in entries if "prompt" in e]
ends = {e["n"]: e["ended"] for e in entries if "ended" in e}
# Each line has seconds since the start, a kind and mostly JSON.
news = [line.rstrip("\n").split(" ", 2) for line in open(news_file) if line.strip()]
saved = json.dumps(json.load(open(saved_file)), ensure_ascii=False)
bad = []


def check(name, holds, why=""):
    print(("ok    " if holds else "FAIL  ") + name + ("" if holds else f": {why}"))
    if not holds: bad.append(name)


def told(kind): return [json.loads(line[2]) for line in news if line[1] == kind]


def tally(names): return ", ".join(f"{names.count(name)} {name}" for name in sorted(set(names)))


if program == "private":
    # Nothing at all goes to an AI, and what is saved comes from this Mac alone.
    check("no AI was asked", not requests, tally([r["kind"] for r in requests]))
    check("no AI program was started", not entries, entries[:3])
    check("no AI was looked for", not told("lookedForAI"))
    lines = json.load(open(saved_file))["transcript"]
    check("the call is marked private", json.load(open(saved_file)).get("isPrivate") is True)
    others = os.listdir(os.path.join(os.path.dirname(os.path.dirname(saved_file)), "Calls"))
    check("nothing of it is beside the other calls", all(name.startswith("A0A0A0A0") for name in others), others)
    check("the transcript is there", len(lines) >= len(talk["lines"]) - 2, f"{len(lines)} of {len(talk['lines'])} lines")
    check("the notes were written on this Mac, after the call", "LOCALWREN" in saved and len(told("askedOnThisMac")) == 1 and
          next(float(line[0]) for line in news if line[1] == "askedOnThisMac") > talk["end"])
    check("the model is gone afterwards", len(told("ended")) == 1)
    check("nothing by an AI is shown", not any(state["answers"] or state["summary"] or state["lookups"] or state["decisions"] or state["followUps"] for state in told("live")))
    seen = [open_ for told_ in told("connections") for open_ in told_["open"]]
    check("no connection leaves this Mac during the call", bool(told("connections")) and not seen, seen)
    words = [word for word in SOURCES if word in saved and word not in talk["start"]["background"]]
    check("nothing from the accounts, files or web is in it", not words, words)
    check("nothing went wrong with the sound", not told("error"), told("error"))
    print(f"{len(bad)} failed" if bad else "All is well.")
    sys.exit(bool(bad))

kinds = [r["kind"] for r in requests]
print("requests:", tally(kinds))
print("ended:", tally(list(ends.values())))
for kind, least in expects["requests"].items():
    if kind in lacks: check(f"never asked for {kind}, which {program} can't do", kind not in kinds or kind == "topic_check")
    else:
        if program == "agy" and kind == "on the web": least = 1  # The other one is about the topic.
        check(f"asked for {kind}", kinds.count(kind) >= least, f"{kinds.count(kind)} of {least}")
if not any(line.get("language") == "HEBREW" for line in talk["lines"]): check("nobody is asked about tech words in English", "jargon" not in kinds)
check("every kind of request is known", "unknown" not in kinds)
check("every request ended", len(ends) == len(requests), f"{len(ends)} of {len(requests)}")

leaks, reached = [], {}
for r in requests:
    given = json.dumps([r["prompt"], r.get("later", [])], ensure_ascii=False)
    found = {source for word, source in SOURCES.items() if word in given}
    reached[r["kind"]] = reached.get(r["kind"], set()) | found
    leaks += [f"request {r['n']}, {r['kind']}, has the {source}" for source in found - ALLOWED.get(r["kind"], set())]
    leaks += [f"the instructions of request {r['n']}, {r['kind']}, have {word}" for word in SOURCES if word in r["instructions"]]
    if r["kind"] not in WITH_TOOLS and r["tools"]: leaks.append(f"request {r['n']}, {r['kind']}, has tools: {r['tools']}")
    if r["kind"] == "on the web" or {"web_search", "WebSearch"} & set(r["tools"]):
        if len(r["tools"]) != 1 or not re.fullmatch(r"\s*<query>[^<>]*</query>\s*", r["prompt"]): leaks.append(f"request {r['n']} on the web has more than its query and search")
print("what reached what:", "; ".join(f"{kind}: {', '.join(sorted(found))}" for kind, found in sorted(reached.items()) if found))
check("nothing got where it mustn't", not leaks, "; ".join(leaks))

live = json.dumps(told("live") + told("briefing"), ensure_ascii=False)
for text in expects.get("shown", []):
    if not any(word in text for word in unseen): check(f"on screen: {text}", text in live or text in json.dumps(told("lines"), ensure_ascii=False))
if "covered" in expects:
    hints = [hint for state in told("live") for answer in state["answers"] for hint in answer["hints"]]
    check("a hint that was said is ticked off", {"text": expects["covered"], "isCovered": True} in hints)
if "quiet" in expects:
    start = next(float(line[2]) for line in news if line[1] == "start")
    since, until = (start + second for second in expects["quiet"])
    asked = [r["kind"] for r in requests if since < r["at"] < until and r["kind"] != "translation"]
    check("nothing is asked in quiet mode", not asked, asked)
names = {line.get("name") for line in json.load(open(saved_file))["transcript"]}
for act in talk.get("does", []) + talk.get("then", []):
    if act["do"] == "rename": check(f"{act['was']} is {act['name']} on every line", act["name"] in names and act["was"] not in names, names)
for text in expects["saved"]: check(f"in the saved call: {text}", text in saved)
for query, least in expects.get("found", {}).items():
    hits = [len(state["calls"]) for state in told("calls") if state["query"] == query]
    check(f"searching for {query} finds {'something' if least else 'nothing'}", bool(hits) and (hits[-1] >= least if least else hits[-1] == 0), hits)
check("the export has the title and the notes", expects["saved"][0] in json.dumps(told("export"), ensure_ascii=False) and expects["saved"][1] in json.dumps(told("export"), ensure_ascii=False))
if any(what["do"] == "open" for what in talk.get("then", [])): check("the saved call opens again", any(report["state"] == "ready" for report in told("report")))
if program:
    delays = [line["seconds"] for line in told("handedOn")]
    print("the user's lines went on after", ", ".join(f"{delay:.1f}" for delay in delays), "s")
    # The rest had the other side speak less than 2 seconds before it, and waits in case it is an echo.
    check("most of the user's lines are passed on at once", bool(delays) and sorted(delays)[len(delays) // 2] < 1, delays)
    if any(line.get("language") == "HEBREW" for line in talk["lines"]):
        check("Hebrew is there as a draft first", bool(told("draft")))
        check("a draft is never beside its line", not told("both"), told("both"))
        drafts = [draft["text"] for draft in told("draft")]
        print("drafts:", len(drafts), "such as", drafts[-1:])
    # When the first, the second and so on was there, however it was understood.
    came = [next((float(at) for at, kind, body in news if kind == "live" and len(json.loads(body)["lines"]) > index), 999) for index in range(len(talk["lines"]))]
    waits = [at - line["ended"] for at, line in zip(came, talk["lines"])]
    late = [line["seconds"] for line in told("lateSound")]
    check("every line is there within 5 s of its end", max(waits) < 5, f"{max(waits):.0f} s, and the made-up sound itself was up to {max(late, default=0):.0f} s late")
    started = [e for e in entries if e.get("started")]
    print(f"{len(started)} programs started, {len(started) - len(set(e['n'] for e in requests))} of them for a request that never came or to list the tools")
    check("no program is left", told("programs")[-1]["alive"] == 0, told("programs"))
    check("nothing went wrong with the sound", not told("error"), told("error"))
print(f"{len(bad)} failed" if bad else "All is well.")
sys.exit(bool(bad))
