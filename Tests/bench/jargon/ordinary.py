#!/usr/bin/env python3
"""Finds the ordinary Hebrew words that would be taken for tech words, and writes them to core/blood/src/jargon_ordinary.blood. Run it again after
a change of jargon_terms.blood, read what it prints, and then run record.py.

  ordinary.py FOLDER

The folder has word data that isn't in this repository, only the few words found with it are:
  he_50k.txt      the most frequent words in Hebrew subtitles, github.com/hermitdave/FrequencyWords, content/2018/he
                  (from OpenSubtitles 2018, CC BY-SA 4.0)
  fleurs-*.tsv    transcripts of read sentences, train, dev and test of FLEURS for he_il, huggingface.co/datasets/google/fleurs
                  (CC BY 4.0)

A word that is spelled exactly as a tech word is said is left out, because most of those are the tech word. The ones that aren't are in ALSO.
"""
import glob, os, re, sys, textwrap
from jargon import CORE, Jargon, light, ordinary

ALSO = set("""
מוביל מובילים המוביל מאסטר מאסטרס גייטס גייט מקורי קורי בילדים בילד תרד ספורט רול רולס נווד נוודים תריס תריסים מתאימות דיילי שרוול שרוולים
הדר ארגו ארגוס מורהאוס טריס בינארי בינאריים ראול גיטס הלוגו מטריקס ספארקס דוקר מתעניינת קיוו קיווה גיטה סטורי נוט קפה מקומית
שארד מנודים טייפ אורקל ג'ובס פייטון קלאודיה מודל אפטי ראפר קונסול פלטפורמה דיסקברי אפלואו קורל רסט ספרינט קלון
תוקן מתוקן מתוקנים מקוריים קונסוליה מאסטרו הוסט
""".split())
HEAD = """// Written by Tests/bench/jargon/ordinary.py, which says where the words are from. Don't edit.
namespace baruch_core.jargon

/// Ordinary Hebrew words, and names, that jargon.blood would take for tech words.
priv const ORDINARY: str = "
"""

j, words = Jargon(blocked=()), set()
for line in open(f"{sys.argv[1]}/he_50k.txt", encoding="utf-8"): words.add(line.split()[0])
for file in glob.glob(f"{sys.argv[1]}/fleurs-*.tsv"):
    for line in open(file, encoding="utf-8"): words |= set(re.findall("[א-ת]+(?:'[א-ת]+)*'?", line.split("\t")[2]))

found, kept = {word for word in ALSO if j.find([word])}, []
for word in words:
    new = j.find([word])
    if not new: continue
    rest = word[len(new[0]):]
    is_exact = any(light(rest[:len(rest) - k] if k else rest) in j.light for k in (0, 1, 2))
    if is_exact and word not in ALSO and rest not in ALSO: kept.append(f"{word}>{new[1]}")
    else: found.add(word)
    if rest in ALSO: found.add(rest)

before = set(ordinary())
with open(f"{CORE}/jargon_ordinary.blood", "w", encoding="utf-8") as file: file.write(HEAD + "\n".join(textwrap.wrap(" ".join(sorted(found)), 150)) + '\n"\n')
print(len(found), "ordinary words. New:", *sorted(found - before), "\nGone:", *sorted(before - found), "\nTaken for tech words:", *sorted(kept))
