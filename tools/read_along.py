r"""LivingWord - read-along player for the messages whose audio has been turned into text.

Makes   Documents\VGR\Read Along.html          (open it in Chrome or Edge)
        Documents\VGR\read_along_data\<code>.js (text + sentence times, one per message)
Uses    Documents\VGR\Whisper_English\<code>.json  (words and times, from audio_to_text.bat)
        Documents\VGR\Audio_English\<code> ....m4a  (the original VGR recordings, not re-encoded)
        the VGR English text, from the publish cache (Documents\LivingWord_cache)

Run it again whenever more messages are finished; only new or changed ones are worked out.
"""
import difflib, gzip, json, os, re, sys, html as H
from pathlib import Path

ARGS = [a for a in sys.argv[1:] if not a.startswith('--')]
MERGED = '--mx' in sys.argv  # the English + Tamil recordings put together, with the Tamil text
TAMIL = '--ta' in sys.argv or MERGED  # the Tamil recordings with the Tamil text
DOCS = Path(ARGS[0]) if ARGS else Path.home() / 'Documents'
VGR = DOCS / 'VGR'
SFX = '_Tamil' if TAMIL else '_English'
AUD, WH = VGR / f'Audio{SFX}', VGR / f'Whisper{SFX}'
OUT = VGR / ('read_along_data_ta' if TAMIL else 'read_along_data')
PAGE = VGR / ('Read Along Tamil.html' if TAMIL else 'Read Along.html')
if MERGED:
    AUD, WH = VGR / 'Audio_EN_TA_Merged', VGR / 'Whisper_Merged'
    OUT, PAGE = VGR / 'read_along_data_mx', VGR / 'Read Along EN+Tamil.html'
CACHE = DOCS / 'LivingWord_cache' / 'publish_cache.json.gz'
OUT.mkdir(parents=True, exist_ok=True)


def sentences(p):
    """(start, end) of each sentence in paragraph text p; [notes—Ed.] stay with their sentence."""
    spans, depth, start, i = [], 0, 0, 0
    while i < len(p):
        ch = p[i]
        if ch == '[': depth += 1
        elif ch == ']': depth = max(0, depth - 1)
        elif ch in '.?!…' and depth == 0:
            j = i + 1
            while j < len(p) and p[j] in '.?!…"”’)\'': j += 1
            if j >= len(p) or p[j].isspace():
                spans.append((start, j)); start = j; i = j; continue
        i += 1
    if start < len(p): spans.append((start, len(p)))
    out = []
    for s, e in spans:
        while s < e and p[s].isspace(): s += 1
        while e > s and p[e - 1].isspace(): e -= 1
        speak = re.sub(r'\[[^\]]*\]?', ' ', p[s:e])
        if not re.search(r'\w', speak):                # only a note: join the sentence before
            if out: out[-1] = (out[-1][0], e, out[-1][2])
            continue
        out.append((s, e, speak))
    return out


norm = lambda w: re.sub(r'[^a-z0-9\u0B80-\u0BFF]', '', w.lower().replace('’', "'"))


def timings(paras, words):
    """[paragraph, start, end, t0, t1] for every sentence: Whisper's words matched to the text."""
    sents = [(pi, s, e, sp) for pi, p in enumerate(paras) for (s, e, sp) in sentences(p)]
    ref, owner = [], []
    for k, (_, _, _, sp) in enumerate(sents):
        for w in re.sub(r'[—–-]+', ' ', sp).replace('…', ' ').split():
            n = norm(w)
            if n: ref.append(n); owner.append(k)
    W = [w for w in words if norm(w[2])]
    hyp = [norm(w[2]) for w in W]
    if not ref or not hyp:
        return [], 0
    t_of = [None] * len(ref)
    for a, b, size in difflib.SequenceMatcher(None, ref, hyp, autojunk=False).get_matching_blocks():
        for i in range(size): t_of[a + i] = (W[b + i][0], W[b + i][1])
    known = [i for i, t in enumerate(t_of) if t]
    if not known:
        return [], 0
    starts = [None] * len(ref)
    for i in known: starts[i] = t_of[i][0]
    for x, y in zip(known, known[1:]):            # words Whisper missed: spread between neighbours
        for i in range(x + 1, y):
            starts[i] = t_of[x][1] + (t_of[y][0] - t_of[x][1]) * (i - x) / (y - x)
    for i in range(0, known[0]): starts[i] = t_of[known[0]][0]
    for i in range(known[-1] + 1, len(ref)): starts[i] = t_of[known[-1]][1]
    first = {}
    for i, o in enumerate(owner): first.setdefault(o, starts[i])
    t0 = []
    for k in range(len(sents)):
        t0.append(max(first.get(k, t0[-1] if t0 else 0), t0[-1] if t0 else 0))
    end_all = W[-1][1] + 1.5
    res = [[p, s, e, round(t0[k], 2), round(t0[k + 1] if k + 1 < len(t0) else end_all, 2)]
           for k, (p, s, e, _) in enumerate(sents)]
    return res, len(known) / len(ref)


def heading_place(heading):
    info = [h.get('t', '') for h in heading or [] if isinstance(h, dict) and h.get('k') == 'info']
    for t in info[1:]:
        if t.strip() and not re.match(r'^\d{2}-\d{4}', t.strip()): return t.strip()
    return ''


# The text as the app has it, from the publish cache. English: VGR. Tamil: your own Word
# files first, then MessageHub, then VGR (the app's order).
def rank(path):
    p = path.replace('\\', '/')
    if TAMIL:
        if '/Tamil_MessageHub/' in p: return 2
        if '/Tamil_VGR/' in p: return 3
        if '/APP_Books/' in p and p.count('/', p.index('/APP_Books/') + 11) == 0: return 1
        return None
    return 1 if '/English_VGR/' in p else None
texts, best = {}, {}
try:
    cache = json.load(gzip.open(CACHE))
    for path, v in cache.get('files', {}).items():
        k = rank(path)
        r = v.get('result')
        if k is None or not r or not isinstance(r[0], str): continue
        c = r[0].upper()
        if c not in best or k < best[c]:
            texts[c], best[c] = r, k
except Exception as e:
    print(f'Could not read the publish cache ({e}). Run publish_books.bat once first.')
    sys.exit(1)

audio = {}
for f in os.listdir(AUD) if AUD.exists() else []:
    if f.lower().endswith(('.m4a', '.mp3')):
        audio[f.split(' ')[0].split('.')[0].upper()] = f
if MERGED:  # (kept in sub-folders too, e.g. Sent\\)
    for f in AUD.rglob('*'):
        if f.suffix.lower() in ('.mp3', '.m4a') and not f.name.startswith('_'):
            audio.setdefault(f.stem.upper(), f.relative_to(AUD).as_posix())

index, made = [], 0
for f in sorted(os.listdir(WH)) if WH.exists() else []:
    if not f.endswith('.json') or f.startswith('_'): continue
    code = f[:-5].upper()
    if code not in texts or code not in audio:
        continue
    _, title, paras, heading = (texts[code] + [None])[:4]
    src = WH / f
    dst = OUT / f'{code}.js'
    nums, body = [], []
    for p in paras:
        m = re.match(r'^\s*(\d{1,4})\s+', p)
        nums.append(m.group(1) if m else '')
        body.append(p[m.end():] if m else p)
    if not dst.exists() or dst.stat().st_mtime < src.stat().st_mtime:
        words = json.load(open(src, encoding='utf-8'))['words']
        sync, match = timings(body, words)
        data = {'code': code, 'n': nums, 'p': body, 's': sync, 'match': round(match, 2)}
        dst.write_text('RA(' + json.dumps(data, ensure_ascii=False, separators=(',', ':')) + ');', encoding='utf-8')
        made += 1
        print(f'  {code}  {title}  - {match:.0%} of the words heard')
    dur = json.load(open(src, encoding='utf-8')).get('duration', 0)
    mq = re.search(r'"match":([\d.]+)', dst.read_text(encoding='utf-8'))
    index.append({'c': code, 't': title, 'pl': heading_place(heading), 'a': audio[code], 'd': dur,
                  'q': float(mq.group(1)) if mq else 0})

page = Path(__file__).with_name('read_along_template.html').read_text(encoding='utf-8')
page = page.replace('/*INDEX*/[]', json.dumps(index, ensure_ascii=False))
# (A recording in a sub-folder: keep its "/" when making the link.)
page = page.replace("encodeURIComponent(m.a)", "m.a.split('/').map(encodeURIComponent).join('/')")
page = page.replace("'Audio_English/'", f"'{AUD.name}/'").replace("'read_along_data/'", f"'{OUT.name}/'")
if TAMIL:
    page = page.replace('<title>Read Along</title>',
                        '<title>Read Along – EN + தமிழ்</title>' if MERGED else '<title>Read Along – தமிழ்</title>')
PAGE.write_text(page, encoding='utf-8')
print(f'\n{len(index)} messages in the player ({made} new or updated).')
print(f'Open: {PAGE}')
