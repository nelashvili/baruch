import sys,collections
sys.path.insert(0,"/Users/netanele/github/baruch/.claude/worktrees/podcast-bench/Tests/bench")
import podcasts as P
from jargon import *
D=sys.argv[1]; names=sys.argv[2].split(","); show=len(sys.argv)>3
j=Jargon(blocked=[w.strip() for w in open("blocked.txt")]); spell=P.read_terms(D+"/terms.txt")
tot={k:collections.Counter() for k in("before","after")}; left=collections.Counter(); worse=[]
for n in names:
    head,turns=P.read_reference(f"{D}/clips/{n}.txt"); _,lines=P.read_heard(f"{D}/clips/{n}.wav","automatic",f"{D}/results/{n}.automatic")
    for k,L in(("before",lines),("after",[(j.fix(t),v) for t,v in lines])):
        s=P.score(turns,L,spell,True); how=collections.Counter(t[1] for t in s["terms"]); N=len(s["terms"])
        tot[k].update(w=s["words"],e=s["errors"],sp=s["spelled"],N=N,**how)
        print(f"{n:16}{k:7} words wrong {s['errors']/s['words']:.1%} ({s['spelled']/s['words']:.1%} or spelled); terms right {how['right']/N:.1%} hebrew {how['hebrew']/N:.1%} wrong {how['wrong']/N:.1%} of {N}")
        if k=="after":
            for t in s["terms"]:
                if t[1]!="right": left[(t[0],t[1],str(t[2]) if len(t)>2 else "")]+=1
for k,c in tot.items(): print(f"ALL {k:7} words wrong {c['e']/c['w']:.1%} ({c['sp']/c['w']:.1%}); right {c['right']/c['N']:.1%} hebrew {c['hebrew']/c['N']:.1%} wrong {c['wrong']/c['N']:.1%} of {c['N']}")
if show: print("; ".join(f"{a}:{b}:{h}" for (a,b,h),n in left.most_common()))
