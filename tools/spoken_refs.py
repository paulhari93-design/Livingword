"""Bible verses he speaks of in words: "Acts the 2nd chapter, the 37th verse",
"the 13th chapter of Hebrews ... the 8th verse". Used by verse_refs.english_links()."""
import re
ORD={'first':1,'second':2,'third':3,'fourth':4,'fifth':5,'sixth':6,'seventh':7,'eighth':8,'ninth':9,'tenth':10,'eleventh':11,'twelfth':12}
NUM=r"(\d{1,3})(?:st|nd|rd|th)?"
ORDW=r"(?:(\d{1,3})(?:st|nd|rd|th)|(first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth))"
BOOK=r"((?:1st|2nd|3rd|First|Second|Third|I{1,3}|[123])\s+)?((?:Saint|St\.?)\s+)?([A-Z][a-z]+(?:\s+of\s+[A-Z][a-z]+)?)"
CH_PATTERNS=[
  re.compile(BOOK+r",?\s+(?:the\s+)?"+ORDW+r"\s+[Cc]hapter"),          # Acts the 2nd chapter
  re.compile(r"(?:the\s+)?"+ORDW+r"\s+[Cc]hapter\s+of\s+(?:the\s+(?:Book|book)\s+of\s+)?"+BOOK),  # 11th chapter of Saint John
  re.compile(BOOK+r"\s+(\d{1,3})(?![\d:]|,\s*\d|\s*(?:st|nd|rd|th|to|and|or|\.?\d))"),  # Saint John 5
]
BARE=re.compile(r"(?:the\s+)?"+ORDW+r"\s+[Cc]hapter(?!\s+of\s+(?:the\s+)?(?:Book\s+of\s+)?(?:(?:1st|2nd|3rd|First|Second|Third|I{1,3}|[123])\s+)?(?:Saint\s+|St\.?\s+)?[A-Z])")
OFCH=re.compile(r",?\s+of\s+(?:the\s+)?"+ORDW+r"\s+[Cc]hapter")
VERSE=re.compile(r"(?:the\s+)?"+ORDW+r"(?:\s+(?:and|to|through)\s+(?:the\s+)?"+ORDW+r")?\s+[Vv]erses?|[Vv]erses?\s+(\d{1,3})(?:\s*(?:-|to|through|and)\s*(\d{1,3}))?")
def _o(a,b): return int(a) if a else (ORD.get(b.lower()) if b else None)
class Spoken:
    def __init__(self, finder):
        self.f=finder
    def chapters(self,text):
        out=[]
        for k,pt in enumerate(CH_PATTERNS):
            for m in pt.finditer(text):
                g=m.groups()
                if k==0: num,saint,name,ch=g[0],g[1],g[2],_o(g[3],g[4])
                elif k==1: ch=_o(g[0],g[1]); num,saint,name=g[2],g[3],g[4]
                else:
                    num,saint,name,ch=g[0],g[1],g[2],int(g[3])
                book=self.f._english_book(num,saint,name)
                if not book: continue
                if k==2 and name in ('Psalm',) : pass
                cnt=self.f.verses.get(book,[])
                if not ch or not 1<=ch<=len(cnt): continue
                out.append((m.start(),m.end(),book,ch))
        # "the 14th chapter" with no book: the book spoken of last (this paragraph or context)
        return sorted(set(out))
    def _other_book(self,text,book):
        for m in re.finditer(BOOK,text):
            b=self.f._english_book(*m.groups())
            if b and b!=book: return True
        return False
    def bare(self,text):
        return [(m.start(),m.end(),_o(m.group(1),m.group(2))) for m in BARE.finditer(text)]
    def verses(self,text):
        out=[]
        for m in VERSE.finditer(text):
            g=m.groups()
            if g[4]: a=int(g[4]); b=int(g[5]) if g[5] else a
            else:
                a=_o(g[0],g[1]); b=_o(g[2],g[3]) or a
            if not a: continue
            out.append((m.start(),m.end(),a,max(a,b)))
        return out
    def find(self, paragraphs):
        """{paragraph: {(book,ch,v)}}, and {paragraph: {(book,ch)}} (chapter spoken of)."""
        links={}; chap={}
        ctx=None; ctx_at=-99
        for i,t in enumerate(paragraphs):
            chs=self.chapters(t); vs=self.verses(t)
            named={(cs,ce) for cs,ce,b,c in chs}
            for bs,be,c in self.bare(t):
                if any(cs<=bs<ce or bs<=cs<be for cs,ce in named): continue
                prev=[x for x in chs if x[1]<=bs]
                book=prev[-1][2] if prev else (ctx[0] if ctx and i-ctx_at<=3 else None)
                if book and c and 1<=c<=len(self.f.verses[book]): chs.append((bs,be,book,c))
            chs.sort()
            for s,e,b,c in chs: chap.setdefault(i,set()).add((b,c))
            for s,e,a,z in vs:
                # nearest chapter mention in this paragraph (within 150 chars), else context
                best=None;d=10**9
                for cs,ce,b,c in chs:
                    dd=min(abs(s-ce),abs(cs-e))
                    if dd<d: d=dd;best=(b,c)
                if best is None or d>150:
                    prev=[x for x in chs if x[1]<=s]
                    if prev: best=(prev[-1][2],prev[-1][3])
                    elif ctx and i-ctx_at<=2 and not self._other_book(t,ctx[0]): best=ctx
                    else: continue
                b,c=best
                # "the 13th verse of the 14th chapter": that chapter, or nothing
                m2=OFCH.match(t,e)
                if m2 and _o(m2.group(1),m2.group(2))!=c: continue
                n=self.f.verses[b][c-1]
                if not 1<=a<=n: continue
                z=min(z,n,a+30)
                for v in range(a,z+1): links.setdefault(i,set()).add((b,c,v))
            if chs: ctx=(chs[-1][2],chs[-1][3]); ctx_at=i
        return links,chap
