"""Minimal reader for Lucene 4.7 compound segments: field names and stored fields."""
import struct, sys, json

class In:
    def __init__(s, b, p=0): s.b=b; s.p=p
    def byte(s): v=s.b[s.p]; s.p+=1; return v
    def int(s): v=struct.unpack('>i',s.b[s.p:s.p+4])[0]; s.p+=4; return v
    def long(s): v=struct.unpack('>q',s.b[s.p:s.p+8])[0]; s.p+=8; return v
    def vint(s):
        v=0; sh=0
        while True:
            x=s.byte(); v|=(x&0x7f)<<sh; sh+=7
            if x<0x80: return v
    vlong=vint
    def string(s):
        n=s.vint(); v=s.b[s.p:s.p+n].decode('utf-8','replace'); s.p+=n; return v
    def header(s):
        magic=s.int(); assert magic==0x3fd76c17, hex(magic)
        codec=s.string(); ver=s.int(); return codec,ver

def entries(cfe):
    i=In(cfe); i.header(); n=i.vint(); out={}
    for _ in range(n):
        name=i.string(); off=i.long(); ln=i.long(); out[name]=(off,ln)
    return out

def fields(fnm):
    i=In(fnm); i.header(); n=i.vint(); out={}
    for _ in range(n):
        name=i.string(); num=i.vint(); bits=i.byte(); i.byte(); i.long()
        m=i.int()
        for _ in range(m): i.string(); i.string()
        out[num]=name
    return out

def lz4(src, dlen, dst):
    start=len(dst)
    while True:
        tok=src.byte(); lit=tok>>4
        if lit==0x0f:
            while True:
                x=src.byte(); lit+=x
                if x!=0xff: break
        dst+=src.b[src.p:src.p+lit]; src.p+=lit
        if len(dst)-start>=dlen: break
        off=src.byte()|(src.byte()<<8)
        ml=tok&0x0f
        if ml==0x0f:
            while True:
                x=src.byte(); ml+=x
                if x!=0xff: break
        ml+=4
        p=len(dst)-off
        for k in range(ml): dst.append(dst[p+k])
        if len(dst)-start>=dlen: break
    del dst[start+dlen:]

def packed(i, count, bits):
    nbytes=(count*bits+7)//8; data=i.b[i.p:i.p+nbytes]; i.p+=nbytes
    val=int.from_bytes(data,'big'); total=nbytes*8; out=[]
    for k in range(count):
        sh=total-(k+1)*bits; out.append((val>>sh)&((1<<bits)-1))
    return out

def ints(i, count):
    bits=i.vint()
    if bits==0: return [i.vint()]*count
    return packed(i,count,bits)

CHUNK=1<<14
def docs(fdt, ndocs, version):
    i=In(fdt); i.header(); i.vint(); i.vint()  # chunkSize, packedIntsVersion
    n=0
    while n<ndocs:
        base=i.vint(); cd=i.vint()
        if cd==1: nsf=[i.vint()]; lens=[i.vint()]
        else: nsf=ints(i,cd); lens=ints(i,cd)
        total=sum(lens); buf=bytearray()
        if total>=2*CHUNK:
            while len(buf)<total: lz4(i, min(CHUNK,total-len(buf)), buf)
        else: lz4(i,total,buf)
        d=In(bytes(buf))
        for k in range(cd):
            doc=[]
            for _ in range(nsf[k]):
                ib=d.vlong(); num=ib>>3; t=ib&7
                if t==0: v=d.string()
                elif t==1: ln=d.vint(); v=d.b[d.p:d.p+ln].hex(); d.p+=ln
                elif t==2: v=d.int()
                elif t==3: v=struct.unpack('>f',d.b[d.p:d.p+4])[0]; d.p+=4
                elif t==4: v=d.long()
                elif t==5: v=struct.unpack('>d',d.b[d.p:d.p+8])[0]; d.p+=8
                else: raise ValueError(t)
                doc.append((num,v))
            yield doc
        n+=cd

def read(prefix):
    cfe=open(prefix+'.cfe','rb').read(); cfs=open(prefix+'.cfs','rb').read()
    si=In(open(prefix+'.si','rb').read()); si.header(); si.string(); ndocs=si.int()
    e=entries(cfe)
    get=lambda ext: cfs[e[ext][0]:e[ext][0]+e[ext][1]]
    names=fields(get('.fnm'))
    for doc in docs(get('.fdt'), ndocs, 0):
        yield [(names.get(n,n),v) for n,v in doc]

# ---- terms (BlockTree, Lucene 4.7) and postings (Lucene41) ----
def field_infos(fnm):
    i=In(fnm); i.header(); n=i.vint(); out={}
    for _ in range(n):
        name=i.string(); num=i.vint(); bits=i.byte(); i.byte(); i.long(); m=i.int()
        for _ in range(m): i.string(); i.string()
        out[name]=(num,bits)
    return out

def terms(tim, fieldnum, has_pos=True, docs_only=()):
    """Yields (term bytes, docFreq, docStartFP, singletonDoc, skipOffset)."""
    i=In(tim); i.header(); i.header(); i.vint()
    i.p=len(tim)-8; diroff=i.long(); i.p=diroff
    nf=i.vint(); root=None; longs=0
    for _ in range(nf):
        f=i.vint(); i.vlong(); n=i.vint(); rc=tim[i.p:i.p+n]; i.p+=n
        if f not in docs_only: i.vlong()
        i.vlong(); i.vint(); ls=i.vint()
        if f==fieldnum: root=rc; longs=ls
    if root is None: return
    code=In(root).vlong(); fp=code>>2
    yield from _block(tim, fp, b'', longs, has_pos)

def _block(tim, fp, prefix, longs, has_pos):
    while True:
        i=In(tim,fp)
        code=i.vint(); ent=code>>1; last=code&1
        code=i.vint(); leaf=code&1; nb=code>>1; suf=In(tim[i.p:i.p+nb]); i.p+=nb
        nb=i.vint(); st=In(tim[i.p:i.p+nb]); i.p+=nb
        nb=i.vint(); me=In(tim[i.p:i.p+nb]); i.p+=nb
        end=i.p
        first=True; doc=pos=0
        subs=[]
        for _ in range(ent):
            if leaf:
                sl=suf.vint(); sub=False
            else:
                c=suf.vint(); sl=c>>1; sub=c&1
            s=suf.b[suf.p:suf.p+sl]; suf.p+=sl
            if sub:
                sc=suf.vlong(); subs.append((prefix+s, fp-sc)); continue
            df=st.vint(); ttf=df+st.vlong() if has_pos else df
            ls=[me.vlong() for _ in range(longs)]
            if first: doc=pos=0; first=False
            doc+=ls[0]
            single=me.vint() if df==1 else -1
            if has_pos and ttf>128: me.vlong()
            skip=me.vlong() if df>128 else -1
            # sub-blocks must be emitted in order with terms: yield pending subs first
            for sp,sfp in subs: yield from _block(tim,sfp,sp,longs,has_pos)
            subs=[]
            yield prefix+s, df, doc, single, skip
        for sp,sfp in subs: yield from _block(tim,sfp,sp,longs,has_pos)
        if last: return
        fp=end

def postings(docf, df, start, single, with_freq=True):
    if single>=0: return [single]
    i=In(docf,start); out=[]; acc=0; left=df
    while left>=128:
        deltas=_forblock(i)
        if with_freq: _forblock(i)
        for d in deltas: acc+=d; out.append(acc)
        left-=128
    for _ in range(left):
        if with_freq:
            c=i.vint(); acc+=c>>1
            if not c&1: i.vint()
        else: acc+=i.vint()
        out.append(acc)
    return out

def _forblock(i):
    bits=i.byte()
    if bits==0: v=i.vint(); return [v]*128
    return packed(i,128,bits)
