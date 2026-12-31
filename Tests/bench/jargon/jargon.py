import re, collections
FINAL=str.maketrans("ךםןףץ","כמנפצ")
def light(w):
    w=re.sub("[\u0591-\u05C7]","",w); w=re.sub("[’׳`´]","'",w).translate(FINAL)
    w=w.replace("ד'","ד").replace("ז'","ג'").replace("ט","ת")
    return re.sub("וו+","ו",re.sub("יי+","י",w))
def loose(w):
    w=light(w).replace("ת'","ת").replace("כ","ק"); w=w[:1]+w[1:].replace("א","")
    return w[:-1] if len(w)>4 and w[-1]=="ה" else w
def bones(w):
    w=loose(w); return w[:1]+re.sub("[ויאהע]","",w[1:])
def far(a,b,most):
    row=list(range(len(b)+1))
    for i,x in enumerate(a,1):
        last,row[0]=row[0],i
        for k,y in enumerate(b,1): last,row[k]=row[k],min(row[k]+1,row[k-1]+1,last+(x!=y))
        if min(row)>most: return most+1
    return row[-1]
def count(b): return len(b.replace("'",""))
class Jargon:
    def __init__(s,path="terms.txt",blocked=()):
        s.light={}; s.bones={}; s.blocked=set(blocked); s.most=1; clash=set()
        for line in open(path):
            if line.startswith("#") or ":" not in line: continue
            en,he=line.strip().split(": ",1)
            for form in he.split(", "):
                if form.endswith("-"): continue
                parts=form.split(" "); s.most=max(s.most,len(parts))
                k=" ".join(map(light,parts)); s.light.setdefault(k,en)
                b=" ".join(map(bones,parts))
                if all(count(x)>=4 for x in b.split(" ")) or len(parts)>1 and count(b)>=6:
                    if s.bones.setdefault(b,en)!=en: clash.add(b)
        s.long=[(loose(k),bones(k),en) for k,en in s.light.items() if " " not in k and count(bones(k))>=4]
        s.known={}
    def near(s,word):
        """A longer word with other vowels, or one that lost or changed a letter."""
        if word in s.known: return s.known[word]
        l,b=loose(word),bones(word); best=None
        if count(b)>=4:
            found=set()
            for k,kb,en in s.long:
                if k[0]!=l[0]: continue
                n=count(kb); most=1 if n<5 else 2
                if b==kb and far(l,k,most)<=most or n>=6 and far(b,kb,1)<=1 and far(l,k,2)<=2: found.add(en)
            if len(found)==1: best=found.pop()
        s.known[word]=best; return best
    def one(s,words):
        """English for these words without a prefix, or None"""
        ws=" ".join(words)
        for tail,end in (("",""),("ים","s"),("ס","s"),("ז","s")):
            if tail and (not ws.endswith(tail) or len(ws)-len(tail)<3): continue
            base=(ws[:-len(tail)] if tail else ws).split(" ")
            en=s.light.get(" ".join(map(light,base))) or (s.near(base[0]) if len(base)==1 else None)
            if en: return en+("" if not end or en.endswith("s") else ("es" if re.search("(sh|ch|x)$",en) else "s")) if not (end and en.endswith("y")) else en[:-1]+"ies"
    def find(s,words):
        """(prefix, english)"""
        if len(words)==1 and words[0] in s.blocked: return None
        en=s.one(words)
        if en: return "",en
        m=re.match("(?:[וש]?כש|[וש]?מה|[ושכ]?[בהלמ]|[ושה]|ו?ש[הבלמ])",words[0])
        for n in (1,2,3):
            p,rest=words[0][:n],words[0][n:]
            if len(rest)<2 or not re.fullmatch("ו?(כש|ש|מ|ש?[בלכמ])?ה?",p) or not p: continue
            if len(words)==1 and rest in s.blocked: continue
            en=s.one([rest]+list(words[1:]))
            if en: return p,en
    def fix(s,text,log=None):
        out=[];at=0
        toks=[(m.start(),m.end(),m[0]) for m in re.finditer("[א-ת\u0591-\u05C7]+(?:['’׳\"״][א-ת]+)*['’׳]?",text)]
        i=0
        while i<len(toks):
            for n in range(min(s.most,len(toks)-i),0,-1):
                span=toks[i:i+n]
                if any(not re.fullmatch("[ -]",text[a[1]:b[0]]) for a,b in zip(span,span[1:])): continue
                got=s.find([t[2] for t in span])
                if got:
                    p,en=got; new=(p+"-" if p else "")+en
                    if log is not None: log[(" ".join(t[2] for t in span),new)]+=1
                    out.append(text[at:span[0][0]]+new); at=span[-1][1]; i+=n; break
            else: i+=1
        return "".join(out)+text[at:]
