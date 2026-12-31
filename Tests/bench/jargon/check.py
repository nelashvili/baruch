import collections,sys
from jargon import *
blocked=[w.strip() for w in open("blocked.txt")] if __import__("os").path.exists("blocked.txt") else []
j=Jargon(blocked=blocked); freq={}
for l in open("data/he_50k.txt"): w,n=l.split(); freq[w]=int(n)
ex={"exact":[], "near":[]}
for w,n in freq.items():
    g=j.find([w])
    if g:
        p,e=g; r=w[len(p):]
        ex["exact" if any(light(r[:len(r)-k] if k else r) in j.light for k in (0,1,2)) else "near"].append((n,w,g))
for k in ex: print("==",k,len(ex[k])); print("; ".join(f"{w}>{p}|{e}({n})" for n,w,(p,e) in sorted(ex[k],reverse=True)[:int(sys.argv[1])]))
log=collections.Counter(); c=0
for s in "train","dev","test":
    seen=set()
    for l in open(f"data/fleurs-{s}.tsv"):
        t=l.split("\t")[2]
        if t in seen: continue
        seen.add(t); c+=len(t.split()); j.fix(t,log)
print("FLEURS words",c,"changed",sum(log.values())); print("; ".join(f"{a}>{b}x{n}" for (a,b),n in log.most_common(80)))
