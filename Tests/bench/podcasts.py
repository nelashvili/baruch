#!/usr/bin/env python3
"""Podcast benchmark: words, English terms and speakers that Baruch gets wrong in real talk about software.

usage: podcasts.py [--data Tests/bench/data/podcasts] [--modes automatic,fixed,apple] [--fresh] [--show] [NAME...]
       podcasts.py --test      checks the scoring itself, on invented text

After `swift build --product transcribe-file` and `swift build --product voice-groups`. Each clip is DATA/clips/NAME.wav
(16 kHz mono) with what is said in it beside it, NAME.txt:
  # Language: hebrew
  # Status: draft            "corrected" once a person has listened to all of it; until then its numbers are provisional
  [00:07] Speaker 1: text    one line per turn, English terms in Latin letters, (?) after anything unsure
Sound and transcripts belong to their makers: they stay in DATA, which git ignores.

Modes: automatic is what a call does by default, fed at the speed of a live call. fixed has the language picked. apple has
it picked too, without the Hebrew model. What was heard is kept in DATA/results, so a rerun only scores, unless --fresh.

  words     wrong, missing and added words against the words said. "um" and a word said twice don't count, on either side.
  lost      runs of 5 or more missing words, and turns of 3 or more words of which nothing was written. invented: 5 or more
            added words in a row.
  terms     English words within Hebrew: right in Latin letters, right in Hebrew letters, or wrong. DATA/terms.txt says which
            spellings are right ("deploy: דיפלוי, דפלוי"); others count as wrong and are listed by --show. A term in
            Hebrew letters is still a wrong word in the first number; "or spelled" counts it as right.
  speakers  words written under someone else, among those heard, when lines are told apart by voice as in a call
            (only automatic, the only mode in which every line has times). Two people in one line count here too.
"""
import argparse, itertools, json, os, re, subprocess, sys, tempfile
from collections import Counter, defaultdict

import voices
from wer import align, words

HERE = os.path.dirname(os.path.abspath(__file__))
BINARY = os.path.join(os.path.dirname(os.path.dirname(HERE)), ".build", "debug", "transcribe-file")
FILLERS = {"אה", "אהה", "אהמ", "אמ", "אממ", "אמם", "אההה", "um", "uh", "uhm", "umm", "hmm", "mm", "mhm", "mmhmm", "er", "ah"}
RUN = 5


def tokens(text):
    text = re.sub(r"\(\?\)|\[[^\]]*\]", " ", text)
    text = re.sub(r"[\"'״׳”“’‘`]", "", text)
    # A Hebrew prefix or ending belongs to its English word, however it is attached: ה-cache, הcache, pod-ים.
    text = re.sub(r"(?<=[א-ת])[-־–](?=[A-Za-z])|(?<=[A-Za-z])[-־–](?=(ים|ות)\b)", "", text)
    text = re.sub(r"(?<!\S)([ובהלכמש]) (?=[A-Za-z])", r"\1", text)
    text = re.sub(r"(?<=\d)[.,](?=\d)", "", text)  # 99.5 and 1,000 are one word
    return [w for w, _ in itertools.groupby(w for w in words(text) if w not in FILLERS)]


def latin(word):
    return "".join(re.findall(r"[a-z0-9]+", word)) if re.search("[a-z]", word) else ""


def read_reference(path):
    head, turns = {}, []
    for line in open(path, encoding="utf-8-sig"):
        line = line.strip()
        if m := re.match(r"# (\w+): (.+)", line):
            head[m[1].lower()] = m[2].strip()
        elif m := re.match(r"\[(\d+):(\d+)\] ([^:]+): ?(.*)", line):
            turns.append((int(m[1]) * 60 + int(m[2]), m[3].strip(), m[4]))
        elif line and not line.startswith("#"):
            sys.exit(f"{path}: not a turn: {line[:60]}")
    return head, turns


def read_terms(path):
    """{spelling: term}, both as `words` leaves them."""
    terms = {}
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            if ":" in line and not line.startswith("#"):
                term, rest = line.split(":", 1)
                terms |= {"".join(words(s)): latin(term.lower()) for s in rest.split(",") if s.strip()}
    return terms


def runs(flags):
    return [len(list(group)) for flag, group in itertools.groupby(flags) if flag]


def in_latin(word, terms):
    """The word with a listed spelling written as its English term, so both ways line up: לסטייגינג is לstaging."""
    for n in range(4):
        if re.fullmatch("[ובהלכמש]*", word[:n]) and word[n:] in terms:
            return word[:n] + terms[word[n:]]
    return word


def score_terms(pairs, said, heard):
    """(term, "right" | "hebrew" | "wrong", what was written there) for every English word in the reference. `pairs` are
    `said` and `heard`, lined up as in_latin. That can put a word next to its place, so the neighbours count too, each once."""
    places, r, h = [], 0, 0
    for a, b in pairs:
        places.append((a and said[r], b and heard[h], b and latin(b)))
        r += a is not None
        h += b is not None
    used, out = set(), []
    for k, (word, there, _) in enumerate(places):
        term = latin(word or "")
        if len(term) < 2:
            continue
        found = next((i for i in (k, k - 1, k + 1) if 0 <= i < len(places) and i not in used
                      and places[i][2] == latin(pairs[k][0])), None)
        if found is None:
            out.append((term, "wrong", there or "-"))
        else:
            used.add(found)
            out.append((term, "right" if latin(places[found][1]) else "hebrew", places[found][1]))
    return out


def score_speakers(pairs, speakers, labels):
    """Words heard, and how many of them are under someone else. Each voice is at most one person, and the best match is used."""
    met, r, h = Counter(), 0, 0
    for said, heard in pairs:
        if said is not None and heard is not None:
            met[(speakers[r], labels[h])] += 1
        r += said is not None
        h += heard is not None
    people, heard_voices = sorted({p for p, _ in met}), sorted({v for _, v in met})
    heard_voices += [None] * max(0, len(people) - len(heard_voices))
    best = max((sum(met[pair] for pair in zip(people, order)) for order in itertools.permutations(heard_voices, len(people))), default=0)
    return met.total(), met.total() - best, len([v for v in heard_voices if v])


def score(turns, lines, spellings, hebrew):
    """`lines` are (text, voice). `spellings` are {spelling: term}."""
    said = [(w, i) for i, (_, _, text) in enumerate(turns) for w in tokens(text)]
    heard = [(w, voice) for text, voice in lines for w in tokens(text)]
    errors, _ = align([w for w, _ in said], [w for w, _ in heard])
    spelled, pairs = align([in_latin(w, spellings) for w, _ in said], [in_latin(w, spellings) for w, _ in heard])
    terms = score_terms(pairs, [w for w, _ in said], [w for w, _ in heard]) if hebrew else []
    lost, r = defaultdict(list), 0
    for a, b in pairs:
        if a is not None:
            lost[said[r][1]].append(b is None)
            r += 1
    result = {
        "words": len(said), "errors": errors, "spelled": spelled,
        "missing": sum(b is None for _, b in pairs), "added": sum(a is None for a, _ in pairs),
        "lost": [n for n in runs(b is None for _, b in pairs) if n >= RUN],
        "turns": sum(len(t) >= 3 and all(t) for t in lost.values()),
        "invented": [n for n in runs(a is None for a, _ in pairs) if n >= RUN],
        "terms": terms, "pairs": pairs,
    }
    if lines and lines[0][1] is not None:
        result["speakers"] = score_speakers(pairs, [turns[i][1] for _, i in said], [v for _, v in heard])
    return result


def listen(sound, language, mode, out):
    env = dict(os.environ)
    with tempfile.TemporaryDirectory() as empty:
        if mode == "apple":
            env["CFFIXED_USER_HOME"] = empty  # where the Hebrew model isn't
        options = ["--times"] if mode == "automatic" else ["--fast"]
        run = subprocess.run([BINARY, "automatic" if mode == "automatic" else language, sound] + options, env=env, capture_output=True, text=True)
    engine = re.search(r"ready, engine: (.+)", run.stderr)
    if run.returncode or not engine:
        sys.exit(f"{sound}, {mode}: {run.stderr[-500:]}")
    with open(out, "w", encoding="utf-8") as f:
        f.write(f"# {engine[1]}\n{run.stdout}")


def tell_apart(sound, lines, out):
    """The voice of each line, as during a call."""
    if not os.path.exists(out):
        with tempfile.NamedTemporaryFile("w", suffix=".json") as spans:
            json.dump([{"line": i, "start": start, "end": end} for i, (start, end, _) in enumerate(lines)], spans)
            spans.flush()
            subprocess.run([voices.BINARY, "embed", sound, spans.name, out], check=True, capture_output=True)
    given = voices.group(out, 0.5, 0.8, 1.0)
    labels = voices.labels({"lines": [{"line": i, "me": False} for i in range(len(lines))]}, given)
    return [labels[i] for i in range(len(lines))]


def read_heard(sound, mode, base):
    head, *rest = open(base + ".txt", encoding="utf-8").read().splitlines()
    if mode != "automatic":
        return head[2:], [(text, None) for text in rest]
    lines = [(float(a), float(b), text) for a, b, text in (line.split("\t", 2) for line in rest)]
    return head[2:], [(text, voice) for (_, _, text), voice in zip(lines, tell_apart(sound, lines, base + ".voices.json"))]


def test():
    spellings = {"דיפלוי": "deploy", "סטייגינג": "staging", "k8s": "kubernetes", "קוברנטיס": "kubernetes"}
    turns = [(0, "Speaker 1", "אה, עשינו deploy ל-staging אתמול בערב (?)"), (5, "Speaker 2", "וה-pipeline נפל?"),
             (8, "Speaker 1", "כן, בגלל Kubernetes [צוחק]"), (11, "Speaker 2", "אני לא מאמין בכלל")]
    assert tokens("ה-cache של cache pod-ים anti-אפיניטי 99.5%") == ["הcache", "של", "cache", "podים", "anti", "אפיניטי", "995%"]
    assert tokens("הcache, ה cache") == ["הcache"] and tokens("כי כי, אה, כי לא") == ["כי", "לא"]
    perfect = score(turns, [(t, s) for _, s, t in turns], spellings, True)
    assert perfect["errors"] == 0 and [t[1] for t in perfect["terms"]] == ["right"] * 4
    assert perfect["speakers"] == (perfect["words"], 0, 2), perfect["speakers"]
    heard = [("עשינו דיפלוי לסטייגינג אתמול בערב", "A"), ("והפייפליין נפל כן בגלל K8s", "B")]
    s = score(turns, heard, spellings, True)
    assert [t[:2] for t in s["terms"]] == [("deploy", "hebrew"), ("staging", "hebrew"), ("pipeline", "wrong"), ("kubernetes", "right")], s["terms"]
    assert (s["words"], s["errors"], s["missing"], s["added"]) == (14, 8, 4, 0), s
    assert s["turns"] == 1 and s["lost"] == [] and s["invented"] == []
    assert s["speakers"] == (10, 3, 2), s["speakers"]  # Speaker 1's answer went into Speaker 2's line
    s = score(turns, heard + [("זה הכול היה חלום רע מאוד", "C")], spellings, True)
    assert s["added"] >= 2 and s["speakers"][2] == 3
    s = score([(0, "Speaker 1", "one two three four five six seven")], [("one uh seven", None)], {}, False)
    assert (s["errors"], s["lost"], s["terms"]) == (5, [5], []) and "speakers" not in s
    s = score([(0, "Speaker 1", "one two")], [("one five four three two one two", None)], {}, False)
    assert s["invented"] == [5]
    print("ok")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("names", nargs="*")
    parser.add_argument("--data", default=os.path.join(HERE, "data", "podcasts"))
    parser.add_argument("--modes", default="automatic,fixed")
    parser.add_argument("--fresh", action="store_true")
    parser.add_argument("--show", action="store_true")
    parser.add_argument("--test", action="store_true")
    args = parser.parse_args()
    if args.test:
        return test()
    clips, results = os.path.join(args.data, "clips"), os.path.join(args.data, "results")
    os.makedirs(results, exist_ok=True)
    spellings = read_terms(os.path.join(args.data, "terms.txt"))
    names = args.names or sorted(f[:-4] for f in os.listdir(clips) if f.endswith(".wav"))
    totals = defaultdict(Counter)
    for mode, name in itertools.product(args.modes.split(","), names):
        sound, base = os.path.join(clips, name + ".wav"), os.path.join(results, f"{name}.{mode}")
        head, turns = read_reference(os.path.join(clips, name + ".txt"))
        hebrew = head["language"] == "hebrew"
        if args.fresh or not os.path.exists(base + ".txt"):
            listen(sound, head["language"], mode, base + ".txt")
            if os.path.exists(base + ".voices.json"):
                os.remove(base + ".voices.json")
        engine, lines = read_heard(sound, mode, base)
        s = score(turns, lines, spellings, hebrew)
        how = Counter(t[1] for t in s["terms"])
        print(f"{name}, {mode} ({engine}){'' if head['status'] == 'corrected' else '  PROVISIONAL: ' + head['status']}")
        spelled = f", {s['spelled'] / s['words']:.1%} or spelled" if hebrew else ""
        print(f"  words     {s['errors'] / s['words']:.1%} wrong{spelled} ({s['words']} words: {s['missing']} missing, {s['added']} added)")
        print(f"  lost      {len(s['lost'])} runs with {sum(s['lost'])} words, {s['turns']} whole turns; invented {len(s['invented'])} runs with {sum(s['invented'])}")
        if s["terms"]:
            n = len(s["terms"])
            print(f"  terms     {how['right'] / n:.1%} right, {how['hebrew'] / n:.1%} right in Hebrew letters, {how['wrong'] / n:.1%} wrong (of {n})")
        if "speakers" in s:
            heard, wrong, count = s["speakers"]
            print(f"  speakers  {wrong / heard:.1%} of words under someone else; {count} voices for {len({t[1] for t in turns})} people")
            totals[mode, hebrew].update(heard=heard, mixed=wrong)
        totals[mode, hebrew].update(clips=1, words=s["words"], errors=s["errors"], spelled=s["spelled"], terms=len(s["terms"]), **how)
        if args.show:
            for term, group in itertools.groupby(sorted(s["terms"]), key=lambda t: t[0]):
                group = list(group)
                kinds = Counter(t[1] for t in group)
                print(f"    {term}: {kinds['right']} right, {kinds['hebrew']} in Hebrew letters, {kinds['wrong']} wrong  " +
                      ", ".join(sorted({t[2] for t in group if t[1] != "right"})))
            for a, b in s["pairs"]:
                if a != b:
                    print(f"    {a or '-'}  ->  {b or '-'}")
    for (mode, hebrew), t in totals.items():
        line = f"ALL {'Hebrew' if hebrew else 'English'}, {mode}: {t['errors'] / t['words']:.1%} of {t['words']} words wrong"
        if t["terms"]:
            line += (f" ({t['spelled'] / t['words']:.1%} or spelled); terms {t['right'] / t['terms']:.1%} right, {t['hebrew'] / t['terms']:.1%} right in Hebrew letters, "
                     f"{t['wrong'] / t['terms']:.1%} wrong (of {t['terms']})")
        if t["heard"]:
            line += f"; {t['mixed'] / t['heard']:.1%} of words under someone else"
        print(line)


if __name__ == "__main__":
    main()
