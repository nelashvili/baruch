# every ordinary Hebrew word that would change is blocked, but for loanwords whose exact spelling was reviewed
import os,re,sys
from jargon import *
ORD=set("מוביל מובילים המוביל מאסטר מאסטרס גייטס גייט מקורי קורי בילדים בילד תרד ספורט רול רולס נווד נוודים תריס תריסים מתאימות דיילי שרוול שרוולים הדר ארגו ארגוס מורהאוס טריס בינארי בינאריים ראול גיטס הלוגו מטריקס ספארקס דוקר מתעניינת קיוו קיווה גיטה מונגו רדיס סטורי נוט קנרי קפה מקומית סרוויס- שארד מנודים טייפ אורקל ג'ובס סאס פייטון קלאודיה סינק ונדר מודל אפטי ראפר קונסול פלטפורמה דיסקברי אפלואו קורל רסט ספרינט קלון".split())
j=Jargon(); vocab=set()
for l in open("data/he_50k.txt"): vocab.add(l.split()[0])
for s in "train","dev","test":
    for l in open(f"data/fleurs-{s}.tsv"): vocab|=set(re.findall("[א-ת]+(?:'[א-ת]+)*'?",l.split("\t")[2]))
for f in __import__("glob").glob("data/wiki*.txt"): vocab|=set(re.findall("[א-ת]+(?:'[א-ת]+)*'?",open(f).read()))
block=set(); keep=[]
for w in vocab:
    g=j.find([w])
    if not g: continue
    r=w[len(g[0]):]; exact=any(light(r[:len(r)-k] if k else r) in j.light for k in (0,1,2))
    if exact and w not in ORD and r not in ORD: keep.append(f"{w}>{g[1]}")
    else: block.add(w if w in ORD or not g[0] else w)
    if r in ORD: block.add(r)
open("blocked.txt","w").write("\n".join(sorted(block)))
print("blocked",len(block),"\nkept:"," ".join(sorted(keep)))
