"""The Bible verses each message paragraph speaks of, as MessageHub links them.

MessageHub (Message Hub Mobile / OpenMessageView) keeps, for every paragraph of every
English message, the list of Bible verses it quotes or speaks of - also when no reference
is said ("Fear not, little flock" -> Luke 12:32; "In the beginning, God" -> Genesis 1:1).
In MessageHub a paragraph with such a list shows a Bible mark; tapping it shows the verses.

Its English text is its own transcript (its paragraphs are not VGR's), so its paragraphs
are matched to the app's English paragraphs word by word; a MessageHub paragraph that
covers two or three of ours gives each verse to the one of ours whose words are most like
the verse. Tamil paragraphs get the verses of the English paragraph they are matched to
(the "align" of the language switch).

1. Extract (on this PC, after MessageHub was installed and opened once):
       python tools\\messagehub_links.py --extract
   reads MessageHub's own index and writes Documents\\LivingWord_cache\\messagehub_links.json.gz
2. publish_books.bat then uses that file (tools/verse_refs.py). Without it nothing changes.
"""
import difflib
import gzip
import hashlib
import json
import re
import sys
from pathlib import Path

DATA = Path.home() / "Documents" / "LivingWord_cache" / "messagehub_links.json.gz"
# What was matched last time (matching is slow, ~0.5 s a message): only new or changed
# messages are matched again.
MATCHED = Path.home() / "Documents" / "LivingWord_cache" / "messagehub_links_matched.json.gz"
# MessageHub's own paragraph numbers (code -> [numbers, in order]), for hub_numbers.py.
NUMBERS = Path.home() / "Documents" / "LivingWord_cache" / "messagehub_numbers.json.gz"
_PACKAGES = Path.home() / "AppData" / "Local" / "Packages"
_OLD_INDEX = Path.home() / "AppData" / "Local" / "LoveDivineFellowship" / "Indexes" / "Message" / "English"

AUTOJUNK = True
_WORD = re.compile(r"[a-z0-9]+")
_STOP = set("""the a an and or but of to in on at by for with from into unto upon as is was were be
been are am it its he him his she her they them their we us our you ye your thou thee thy i me my
that this these those there here then than so not no yea all any which who whom what when where
shall will would should could may might must can do did does have has had hath doth let said say
saith come came go went one up down out over also even now very more thing things""".split())


def _words(text):
    return _WORD.findall(text.lower().replace("’", "").replace("'", ""))


# ------------------------------------------------------------------ extract (on the PC)

def extract():
    """MessageHub's index -> DATA: {code: [[text, [verse ordinal, ...]], ...]} (paragraph order).
    A verse ordinal counts the KJV verses from Genesis 1:1 = 1 to Revelation 22:21 = 31102."""
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import lucene47 as L
    hub = sorted(_PACKAGES.glob("CloverdaleBibleway.MessageHub*/LocalState/indexes/message-en"))
    folder = hub[0] if hub else _OLD_INDEX
    if not folder.is_dir():
        sys.exit("MessageHub's index was not found. Install Message Hub, open it once (English), then run this again.")
    segments = sorted({p.stem for p in folder.glob("_*.cfs")})
    print(f"Reading MessageHub's index ({len(segments)} parts) in {folder} ...")
    out = {}
    for seg in segments:
        for doc in L.read(str(folder / seg)):
            m = {}
            for k, v in doc:
                m.setdefault(k, []).append(v)
            code = (m.get("DateCode") or m.get("refNum") or [None])[0]
            num = (m.get("BlockNumber") or m.get("block") or [None])[0]
            text = (m.get("BlockText") or m.get("content") or [""])[0]
            if not code or num is None:
                continue
            verses = sorted({int(x) for x in m.get("VerseIds", [])})
            text = re.sub(r"[\x1f\r\n]+", " ", text)
            out.setdefault(code.upper(), []).append((int(num), text, verses))
    data = {c: [[t, v] for _, t, v in sorted(blocks)] for c, blocks in out.items()}
    DATA.parent.mkdir(parents=True, exist_ok=True)
    NUMBERS.write_bytes(gzip.compress(json.dumps(
        {c: [n for n, _, _ in sorted(blocks)] for c, blocks in out.items()}).encode("utf-8"), 9))
    DATA.parent.mkdir(parents=True, exist_ok=True)
    DATA.write_bytes(gzip.compress(json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode("utf-8"), 9))
    linked = sum(1 for b in data.values() for _, v in b if v)
    print(f"{len(data)} messages, {sum(len(b) for b in data.values())} paragraphs, "
          f"{linked} with Bible verses -> {DATA}")


# ------------------------------------------------------------------ match (when publishing)

class HubLinks:
    def __init__(self, bible_folder: Path, data_file: Path = DATA, matched_file: Path = MATCHED):
        self.data = json.loads(gzip.decompress(data_file.read_bytes()).decode("utf-8"))
        books = json.loads((bible_folder / "books.json").read_text(encoding="utf-8"))
        self.verse = [None]          # ordinal -> (book, chapter, verse)
        self.words = [frozenset()]   # ordinal -> the less common words of the verse
        for b in books:
            f = bible_folder / "kjv" / b["f"]
            for c, chapter in enumerate(json.loads(f.read_text(encoding="utf-8"))["c"], 1):
                for v, text in enumerate(chapter, 1):
                    self.verse.append((b["n"], c, v))
                    self.words.append(frozenset(w for w in _words(text) if w not in _STOP))
        self._cache = {}
        self.numbers = {}  # code -> MessageHub's paragraph numbers, in order
        try:
            self.numbers = json.loads(gzip.decompress(NUMBERS.read_bytes()).decode("utf-8"))
        except Exception:
            pass
        self.matched_file = matched_file
        self.matched, self.used, self.new = {}, set(), 0
        try:
            self.matched = json.loads(gzip.decompress(matched_file.read_bytes()).decode("utf-8"))
        except Exception:
            pass

    def save(self):
        """Keeps what was matched for next time (only what is still used)."""
        if not self.new:
            return
        keep = {k: v for k, v in self.matched.items() if k in self.used}
        try:
            self.matched_file.parent.mkdir(parents=True, exist_ok=True)
            self.matched_file.write_bytes(gzip.compress(
                json.dumps(keep, separators=(",", ":")).encode("utf-8"), 6))
        except Exception:
            pass

    # Messages we keep in parts that MessageHub has as one (62-0318 -> 62-0318M + 62-0318A):
    # each part is matched against the whole (the other part's paragraphs find nothing).
    PARTS = {"62-0318M": "62-0318", "62-0318A": "62-0318"}
    # MessageHub has these two the other way round from VGR (its 52-0725 is VGR's 52-0726,
    # "Good evening, friends. Very happy to be here tonight…", and the other way).
    SWAPPED = {"52-0725": "52-0726", "52-0726": "52-0725"}

    def _key(self, code):
        k = code.upper()
        if k in self.SWAPPED:
            return self.SWAPPED[k]
        return k if k in self.data else self.PARTS.get(k, k)

    def __contains__(self, code):
        return self._key(code) in self.data

    def english(self, code: str, paragraphs) -> dict:
        """{our paragraph index: {(book, chapter, verse), ...}} for one English message."""
        key = code.upper()
        if key in self._cache:
            return self._cache[key]
        blocks = self.data.get(self._key(code))
        if not blocks or not any(v for _, v in blocks):
            self._cache[key] = {}
            return {}
        h = hashlib.sha1(json.dumps([key, list(paragraphs), blocks], ensure_ascii=False)
                         .encode("utf-8")).hexdigest()
        self.used.add(h)
        if h in self.matched:
            out = {int(i): {tuple(x) for x in vs} for i, vs in self.matched[h]}
            self._cache[key] = out
            return out
        out = self._match(paragraphs, blocks)
        self.matched[h] = [[i, sorted(vs)] for i, vs in sorted(out.items())]
        self.new += 1
        self._cache[key] = out
        return out

    @staticmethod
    def _where(paragraphs, blocks):
        """MessageHub paragraph (index) -> {our paragraph: how many of its words are there}."""
        ours, our_para = [], []
        for i, text in enumerate(paragraphs):
            w = _words(text)
            ours += w
            our_para += [i] * len(w)
        hub, hub_block = [], []
        for j, (text, _) in enumerate(blocks):
            w = _words(text)
            hub += w
            hub_block += [j] * len(w)
        where = {}
        sm = difflib.SequenceMatcher(None, ours, hub, autojunk=AUTOJUNK)
        for a, b, n in sm.get_matching_blocks():
            for k in range(n):
                j, i = hub_block[b + k], our_para[a + k]
                d = where.setdefault(j, {})
                d[i] = d.get(i, 0) + 1
        return where

    def block_spans(self, code, paragraphs):
        """MessageHub's paragraph number -> (first, last) of our English paragraphs it is.
        (MessageHub numbers a message's Tamil and English paragraphs the same way, so this
        also tells where a MessageHub Tamil paragraph is in VGR's English.)"""
        key = self._key(code)
        blocks = self.data.get(key)
        if not blocks:
            return {}
        numbers = self.numbers.get(key) or list(range(1, len(blocks) + 1))
        if len(numbers) != len(blocks):
            return {}
        out = {}
        for j, d in self._where(paragraphs, blocks).items():
            total = sum(d.values())
            cands = [i for i, n in d.items() if n >= 3 or n >= 0.3 * total]
            if cands:
                out[numbers[j]] = (min(cands), max(cands))
        return out

    def _match(self, paragraphs, blocks):
        out = {}
        if True:
            where = self._where(paragraphs, blocks)
            para_words = {}
            for j, (text, verses) in enumerate(blocks):
                if not verses or j not in where:
                    continue
                total = sum(where[j].values())
                cands = [i for i, n in where[j].items() if n >= 3 or n >= 0.3 * total]
                if not cands:
                    continue
                main = max(cands, key=lambda i: where[j][i])
                for ordinal in verses:
                    if not 0 < ordinal < len(self.verse):
                        continue
                    best = main
                    if len(cands) > 1:
                        vw = self.words[ordinal]
                        score = {}
                        for i in cands:
                            if i not in para_words:
                                para_words[i] = set(_words(paragraphs[i]))
                            score[i] = len(vw & para_words[i])
                        top = max(cands, key=lambda i: (score[i], where[j][i]))
                        if score[top] >= 2 and score[top] > score[main]:
                            best = top
                    out.setdefault(best, set()).add(self.verse[ordinal])
        return out

    def tamil(self, code: str, en_paragraphs, align) -> dict:
        """The same for a Tamil message: each Tamil paragraph gets the verses of the English
        paragraph it is matched to (align: Tamil paragraph -> English paragraph)."""
        if not align or en_paragraphs is None:
            return {}
        en = self.english(code, en_paragraphs)
        out = {}
        for t, e in enumerate(align):
            if e in en:
                out[t] = set(en[e])
        return out


if __name__ == "__main__":
    if "--extract" in sys.argv:
        extract()
    else:
        print(__doc__)
