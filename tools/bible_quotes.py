"""Bible verses quoted in a message paragraph without a written reference, found by the
words themselves: a long enough run of a KJV verse's exact words, said in a row.

    "…fear no evil for Thou art with me, Thy rod and Thy staff they comfort me…" -> Psalm 23:4
    "Be of good cheer; it is I; be not afraid."                                 -> Mark 6:50

The old forms count as the new ones (thee/thou/ye = you, hath = has, -eth = -s), so a
quote in today's words is found too. Taken only when it is clear:
  - at least 8 words in a row of the verse (or 7 with at least 2 less common words), and
  - no other verse has that same run (parallel verses in the Gospels are left out, unless
    one of them has a longer run).
A shorter quote (5 to 7 words) is taken when the same chapter is spoken of within 3
paragraphs (a reference, MessageHub's link or a clear quote): he is reading or speaking
from that chapter.
Checked against MessageHub's own links: shorter runs, or runs in several verses, were too
often a different verse ("the word of the LORD came unto him", in many verses).
"""
import collections
import json
import re
from pathlib import Path

_OLD = {
    "hath": "has", "doth": "does", "saith": "says", "thee": "you", "thou": "you", "ye": "you",
    "thy": "your", "thine": "your", "unto": "to", "spake": "spoke", "shalt": "shall",
    "art": "are", "hast": "have", "didst": "did", "wilt": "will", "canst": "can",
    "wast": "was", "dost": "do",
}
_STOP = set("""the a an and or but of to in on at by for with from into upon as is was were be been
are am it its he him his she her they them their we us our you your i me my that this these those
there here then than so not no all which who shall will said says""".split())

GRAM = 4          # words looked up together
MIN_RUN = 8       # words in a row that make a quote
MIN_RUN_RARE = 7  # ... or this many, with at least 2 less common words
SHORT_RUN = 5     # a short quote: 5 to 7 words in a row, of only one verse ...
NEAR = 3          # ... taken when that chapter is spoken of within 3 paragraphs
RARE = 300        # a word in fewer verses than this is "less common"
COMMON = 40       # a 4-word run in more verses than this is not looked up ("and it came to")


def _norm(w):
    w = _OLD.get(w, w)
    if len(w) > 5 and w.endswith("eth"):
        w = w[:-3] + "s"
    return w


def _words(text):
    t = text.lower().replace("’", "").replace("'", "")
    return [_norm(w) for w in re.findall(r"[a-z0-9]+", t)]


class BibleQuotes:
    def __init__(self, bible_folder: Path):
        books = json.loads((bible_folder / "books.json").read_text(encoding="utf-8"))
        index = collections.defaultdict(set)
        self.count = collections.Counter()  # word -> in how many verses
        for b in books:
            f = bible_folder / "kjv" / b["f"]
            if not f.exists():
                continue
            for c, chapter in enumerate(json.loads(f.read_text(encoding="utf-8"))["c"], 1):
                for v, text in enumerate(chapter, 1):
                    w = _words(text)
                    key = (b["n"], c, v)
                    for x in set(w):
                        self.count[x] += 1
                    for i in range(len(w) - GRAM + 1):
                        index[tuple(w[i:i + GRAM])].add(key)
        self.index = {g: vs for g, vs in index.items() if len(vs) <= COMMON}
        self._seen = {}  # (English and Tamil look in the same English paragraphs)

    def find(self, text):
        """{(book, chapter, verse)} clearly quoted in text."""
        return self.find_both(text)[0]

    def find_both(self, text):
        """({clear quotes}, {short quotes}): a short quote (5 to 7 words in a row of only one
        verse) counts only when that chapter is spoken of close by (see near())."""
        if text not in self._seen:
            self._seen[text] = self._find(text)
        return self._seen[text]

    def _find(self, text):
        w = _words(text)
        best = {}  # verse -> (longest run, its words)
        cur = {}   # verse -> [start, last gram position, run length]
        for i in range(len(w) - GRAM + 1):
            for key in self.index.get(tuple(w[i:i + GRAM]), ()):
                r = cur.get(key)
                if r and r[1] == i - 1:
                    r[1] = i
                    r[2] += 1
                else:
                    r = cur[key] = [i, i, GRAM]
                if r[2] > best.get(key, (0,))[0]:
                    best[key] = (r[2], tuple(w[r[0]:r[0] + r[2]]))
        same = collections.Counter(run for _n, run in best.values())
        ok, short = {}, {}
        for key, (n, run) in best.items():
            if same[run] > 1:
                continue  # the same words are in another verse too
            rare = sum(1 for x in set(run) if x not in _STOP and self.count[x] < RARE)
            if n >= MIN_RUN or (n >= MIN_RUN_RARE and rare >= 2):
                ok[key] = " " + " ".join(run) + " "
            elif n >= SHORT_RUN and rare >= 1:
                short[key] = " " + " ".join(run) + " "
        # A shorter run that is part of a longer one quotes the longer one's verse
        # (Mark 13:30 inside Matthew 24:34).
        both = {**short, **ok}

        def inside(k, r):
            return any(o != k and len(ro) > len(r) and r in ro for o, ro in both.items())

        return ({k for k, r in ok.items() if not inside(k, r)},
                {k for k, r in short.items() if not inside(k, r)})


def near(links, short, width=NEAR):
    """Adds the short quotes (paragraph -> verses) whose chapter is spoken of within
    [width] paragraphs (links: paragraph -> verses already known: references, MessageHub,
    clear quotes). Checked against MessageHub: then they are nearly always right ("he that
    cometh to me" with John 6 read just before); alone, too often not."""
    chapters = {i: {(b, c) for b, c, _v in vs} for i, vs in links.items()}
    out = {i: set(vs) for i, vs in links.items()}
    for i, vs in short.items():
        around = set()
        for j in range(i - width, i + width + 1):
            around |= chapters.get(j, set())
        for key in vs:
            if key[:2] in around:
                out.setdefault(i, set()).add(key)
    return out
