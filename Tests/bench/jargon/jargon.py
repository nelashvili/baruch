#!/usr/bin/env python3
"""English tech words that speech recognition wrote in Hebrew letters, in Latin ones: what core/blood/src/jargon.blood and jargon_check.blood do,
in Python. This came first and was measured, so the core is held to it: record.py writes the cases. The words are read from the core.

  jargon.py FILE    writes the lines of a text file as they would be in a call
"""
import difflib, json, os, re, sys

CORE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../core/blood/src")


def listed(name):
    """What is between the quotation marks of the one text in this file of the core."""
    return re.search(r'= r?"\n(.*?)\n"', open(f"{CORE}/{name}.blood", encoding="utf-8").read(), re.S)[1]


def terms(): return listed("jargon_terms").splitlines()
def ordinary(): return listed("jargon_ordinary").split()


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
    def __init__(s,blocked=None):
        s.light={}; s.blocked=set(ordinary() if blocked is None else blocked); s.most=1
        for line in terms():
            en,he=line.split(": ",1)
            for form in he.split(", "):
                parts=form.split(" "); s.most=max(s.most,len(parts))
                s.light.setdefault(" ".join(map(light,parts)),en)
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
SOUND={"ב":"b","ג":"g","ד":"d","ז":"z","ח":"k","ת":"t","ק":"k","ל":"l","מ":"m","נ":"n","ס":"s","פ":"p","צ":"s","ר":"r","ש":"s","ו":"","י":"","א":"","ה":"","ע":"","'":""}
def en(w):
    w=w.lower()
    for a,b in (("ck","k"),("ph","p"),("sh","s"),("ch","s"),("th","t"),("x","ks"),("qu","k"),("tion","sn"),("c","k"),("v","b"),("f","p"),("j","g"),("w","")): w=w.replace(a,b)
    return re.sub(r"(.)\1","\\1",re.sub("[^bdgklmnprstz]","",w))
def he(w): return re.sub(r"(.)\1","\\1","".join(SOUND.get(c,c if c.isascii() and c.isalnum() else "") for c in loose(w).lower()))
def ok(heard,meant,line):
    if not re.search(r"(?<![\wא-ת])"+re.escape(heard)+r"(?![\wא-ת])",line) or len(heard.split())>3 or heard==meant: return False
    if not re.search("[A-Za-z]{2}",meant) or len(meant)>40 or not re.search("[א-ת]",heard): return False
    m=re.match("([ובהלכמש]{0,3})-(.+)",meant); core=heard; pre=""
    if m: pre,meant=m.groups(); core=heard[len(pre):] if heard.startswith(pre) else heard
    if re.search("[א-ת]",meant): return False
    a="".join(he(x) if re.search("[א-ת]",x) else x for x in core.split()); b="".join(map(en,meant.split()))
    return bool(a and b) and difflib.SequenceMatcher(None,a,b).ratio()>=.6
def put_right(lines,reply):
    """The lines, which are (text, whether it is in Hebrew), with what the reply of the AI puts right."""
    m=re.search(r"\[.*\]",reply,re.S); texts=[t for t,_ in lines]
    try: fixes=json.loads(m[0]) if m else []
    except ValueError: return texts
    for f in fixes:
        try: i,heard,meant=int(f["line"])-1,f["heard"]+"",f["meant"]+""
        except (KeyError,TypeError,ValueError): continue
        if 0<=i<len(texts) and lines[i][1] and ok(heard,meant,texts[i]):
            texts[i]=re.sub(r"(?<![\wא-ת])"+re.escape(heard)+r"(?![\wא-ת])",lambda _:meant,texts[i])
    return texts


if __name__=="__main__":
    j=Jargon()
    for line in open(sys.argv[1],encoding="utf-8"): print(j.fix(line.rstrip("\n")))
