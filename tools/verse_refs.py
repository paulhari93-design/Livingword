"""Which message paragraphs quote each Bible verse ("Messages" for a verse in the app's Bible).

The Bible references are found in every message paragraph exactly as the app finds them
to underline them (lib/data/scripture.dart; keep the two the same): "Hebrews 13:8",
"St. John 3:16-18", "I Corinthians 13:1", "எபி. 13:8", "யோவான் 3:16".

Stored in Firestore, one document per Bible book and language, so a publish uploads only
the books whose list changed:
    catalog/verse_refs_<lang>        {schema, books: {"43": <hash>, ...}}
    verse_refs_<lang>/<book>         {v: <hash>, z: gzip+base64 of
                                       {"3:16": [["57-0623", 12], ...], ...}}
(the paragraph number is its place in the message, counted from 0, as in the app).
"""
import base64
import gzip
import hashlib
import json
import re
from pathlib import Path

SCHEMA = 1
MAX_RANGE = 50  # "Psalm 119:1-176": only the first verses count

_EXTRA_EN = {
    'psalm': 19, 'revelations': 66, 'song of solomon': 22, 'songs': 22, 'canticles': 22,
    'saint john': 43, 'st john': 43, 'saint matthew': 40, 'st matthew': 40, 'saint mark': 41,
    'st mark': 41, 'saint luke': 42, 'st luke': 42, 'the acts': 44, 'acts of the apostles': 44,
    'revelation of jesus christ': 66,
}
_EXTRA_TA = {
    'லூக்கா': 42, 'லூக்': 42, 'மத்': 40, 'மாற்': 41, 'யோ': 43, 'யோவா': 43, 'அப்': 44,
    'அப்போஸ்தலர்': 44, 'அப்போ': 44, 'வெளி': 66, 'வெளிப்படுத்தல்': 66, 'எபி': 58, 'எபே': 49,
    'எசே': 26, 'ஏசா': 23, 'ஆதி': 1, 'யாத்': 2, 'லேவி': 3, 'எண்': 4, 'உபா': 5, 'சங்': 19,
    'சங்கீதங்கள்': 19, 'நீதி': 20, 'பிர': 21, 'எரே': 24, 'தானி': 27, 'சக': 38, 'மல்': 39,
    'கலா': 48, 'பிலி': 50, 'கொலோ': 51, 'யாக்': 59, 'ரோ': 45, 'தீத்': 56,
}

# (as in the app: English names start with a capital; Dart's \b and \s are ASCII-like)
_EN_RE = re.compile(
    r"\b((?:[123]|I{1,3}|First|Second|Third|1st|2nd|3rd)\s+)?((?:St\.?|Saint)\s+)?"
    r"([A-Z][a-z]+(?:\s+of\s+[A-Z][a-z]+)?)\s+([0-9]{1,3}):([0-9]{1,3})(?:\s*[-–]\s*([0-9]{1,3}))?",
    re.ASCII)
_TA_RE = re.compile(
    r"((?:[123]\s?))?((?:பரிசுத்த|பரி\.)\s?)?([஀-௿]+(?:\s[஀-௿]+)?)\.?"
    r"\s?([0-9]{1,3})\s?:\s?([0-9]{1,3})(?:\s?[-–]\s?([0-9]{1,3}))?")


def _key(s):
    return re.sub(r"\s+", " ", s.lower().replace(".", "")).strip()


def _ta_key(s):
    return re.sub(r"\s+", " ", s.replace("லுூ", "லூ").replace(".", "")).strip()


def _number(s):
    if s is None:
        return None
    t = s.strip().lower()
    return {"1": 1, "i": 1, "first": 1, "1st": 1, "2": 2, "ii": 2, "second": 2, "2nd": 2,
            "3": 3, "iii": 3, "third": 3, "3rd": 3}.get(t)


class Finder:
    def __init__(self, bible_folder: Path):
        books = json.loads((bible_folder / "books.json").read_text(encoding="utf-8"))
        self.en = {_key(b["en"]): b["n"] for b in books}
        self.ta = {_ta_key(b["ta"]): b["n"] for b in books}
        self.en.update(_EXTRA_EN)
        self.ta.update(_EXTRA_TA)
        self._ta_seen = {}  # (number, name) -> book (the same names come again and again)
        # How many verses each chapter has (KJV), to drop references that don't exist.
        self.verses = {}
        kjv = bible_folder / "kjv"
        for b in books:
            f = (kjv / b["f"]) if (kjv / b["f"]).exists() else (bible_folder / b["f"])
            chapters = json.loads(f.read_text(encoding="utf-8"))["c"]
            self.verses[b["n"]] = [len(c) for c in chapters]

    def _english_book(self, num, saint, name):
        n = _number(num)
        base = _key(name)
        if n is not None:
            return self.en.get(f"{n} {base}")
        if saint is not None:
            return self.en.get(f"saint {base}") or self.en.get(base)
        return self.en.get(base)

    def _tamil_book(self, num, name):
        key = (num, name)
        if key not in self._ta_seen:
            self._ta_seen[key] = self._tamil_book_new(num, name)
        return self._ta_seen[key]

    def _tamil_book_new(self, num, name):
        n = _number(num)
        base = _ta_key(name)
        for _ in range(2):
            full = f"{n} {base}" if n is not None else base
            if full in self.ta:
                return self.ta[full]
            if len(base) >= 2:
                matches = set()
                for k, v in self.ta.items():
                    kn = int(k[0]) if re.match(r"[123] ", k) else None
                    kb = k[2:] if kn is not None else k
                    if kn == n and kb.startswith(base):
                        matches.add(v)
                if len(matches) == 1:
                    return matches.pop()
            parts = base.split(" ")
            if len(parts) < 2:
                break
            base = parts[-1]
        return None

    def find(self, text):
        """(book, chapter, first verse, last verse) of each reference in text."""
        out = []
        for m in _EN_RE.finditer(text):
            book = self._english_book(m.group(1), m.group(2), m.group(3))
            if book:
                out.append((book, m))
        for m in _TA_RE.finditer(text):
            book = self._tamil_book(m.group(1), m.group(3))
            if book:
                out.append((book, m))
        refs = []
        for book, m in out:
            ch, v = int(m.group(4)), int(m.group(5))
            last = int(m.group(6)) if m.group(6) else v
            if last < v:
                last = v
            counts = self.verses.get(book, [])
            if not 1 <= ch <= len(counts) or not 1 <= v <= counts[ch - 1]:
                continue
            last = min(last, counts[ch - 1], v + MAX_RANGE - 1)
            refs.append((book, ch, v, last))
        return refs


def build(finder: Finder, books: dict, quotes=None, hub=None, lang="en", en_books=None) -> dict:
    """books: code -> {"json"}. Returns {book: {"ch:v": [[code, paragraph], ...]}}.
    quotes: bible_quotes.BibleQuotes, the verses quoted without a reference (found in the
    English text; Tamil gets them through the English paragraph it is matched to).
    hub: MessageHub's links (messagehub_links.HubLinks): the verses each paragraph speaks
    of, also without a reference. For Tamil, through the English message (en_books)."""
    out = {}
    en_upper = {c.upper(): b for c, b in (en_books or {}).items()}

    from spoken_refs import Spoken
    spoken = Spoken(finder)

    def english_links(code, en_paragraphs):
        """{English paragraph: verses} from MessageHub and from the quotes found here."""
        links = {}
        if hub is not None and code in hub:
            try:
                for i, vs in hub.english(code, en_paragraphs).items():
                    links.setdefault(i, set()).update(vs)
            except Exception as e:  # never stop a publish for this
                print(f"  (MessageHub links of {code} skipped: {e})")
        if quotes is not None:
            from bible_quotes import near
            short = {}
            for i, text in enumerate(en_paragraphs):
                clear, maybe = quotes.find_both(text)
                if clear:
                    links.setdefault(i, set()).update(clear)
                if maybe:
                    short[i] = maybe
                # (references too: they tell which chapter he is in)
                for book, ch, v, last in finder.find(text):
                    links.setdefault(i, set()).update((book, ch, x) for x in range(v, last + 1))
            # Spoken references ("Acts the 2nd chapter, the 37th verse"); a chapter he
            # names also tells near() which chapter the short quotes around it are from.
            try:
                verses, chapters = spoken.find(en_paragraphs)
                for i, vs in verses.items():
                    links.setdefault(i, set()).update(vs)
                for i, cs in chapters.items():
                    links.setdefault(i, set()).update((b, c, 0) for b, c in cs)
            except Exception as e:  # never stop a publish for this
                print(f"  (spoken references of {code} skipped: {e})")
            links = near(links, short)
            links = {i: {x for x in vs if x[2]} for i, vs in links.items()}
            links = {i: vs for i, vs in links.items() if vs}
        return links

    for code in sorted(books):
        data = json.loads(books[code]["json"])
        paragraphs = data.get("paragraphs", [])
        linked = {}
        if lang == "en":
            linked = english_links(code, paragraphs)
        elif code.upper() in en_upper and data.get("align"):
            # Tamil: the verses of the English paragraph each Tamil one is matched to.
            en_p = json.loads(en_upper[code.upper()]["json"]).get("paragraphs", [])
            en_links = english_links(code, en_p)
            for t, e in enumerate(data["align"]):
                if e in en_links:
                    linked[t] = set(en_links[e])
        for i, text in enumerate(paragraphs):
            seen = set()
            for book, ch, v, last in finder.find(text):
                for verse in range(v, last + 1):
                    seen.add((book, ch, verse))
            seen |= linked.get(i, set())
            for book, ch, verse in sorted(seen):
                out.setdefault(book, {}).setdefault(f"{ch}:{verse}", []).append([code, i])
    return out


def sync_verse_refs(db, lang: str, books: dict, bible_folder: Path, dry_run: bool, hub=None,
                    en_books=None):
    """Uploads the books of the Bible whose list of quoting messages changed."""
    label = "Tamil" if lang == "ta" else "English"
    if not books:
        return
    finder = Finder(bible_folder)
    # Where the message says the book, chapter and verse (e.g. "Hebrews 13:8").
    # Also the verses quoted without a reference: MessageHub's links (hub), and the quotes
    # found here by their words (bible_quotes.py, only the clear ones).
    from bible_quotes import BibleQuotes
    if not hasattr(sync_verse_refs, "_quotes"):
        sync_verse_refs._quotes = BibleQuotes(bible_folder)
    refs = build(finder, books, sync_verse_refs._quotes, hub=hub, lang=lang, en_books=en_books)
    meta_ref = db.document(f"catalog/verse_refs_{lang}")
    snap = meta_ref.get()
    old = (snap.to_dict() or {}) if snap.exists else {}
    old_books = old.get("books", {}) if old.get("schema") == SCHEMA else {}
    new_books, changed = {}, []
    payloads = {}
    for book, data in refs.items():
        text = json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
        h = hashlib.sha1(text.encode("utf-8")).hexdigest()[:12]
        new_books[str(book)] = h
        if old_books.get(str(book)) != h:
            changed.append(book)
            payloads[book] = (h, text)
    gone = [b for b in old_books if b not in new_books]
    total = sum(len(v) for d in refs.values() for v in d.values())
    if not changed and not gone:
        print(f"Bible verses quoted in the {label} messages: no change ({total} references).")
        return
    if dry_run:
        print(f"Bible verses quoted in the {label} messages: would upload {len(changed)} book(s).")
        return
    col = db.collection(f"verse_refs_{lang}")
    for book in changed:
        h, text = payloads[book]
        z = base64.b64encode(gzip.compress(text.encode("utf-8"), 9)).decode("ascii")
        col.document(str(book)).set({"v": h, "z": z})
    for b in gone:
        col.document(b).delete()
    meta_ref.set({"schema": SCHEMA, "books": new_books})
    print(f"Bible verses quoted in the {label} messages: {total} references; "
          f"{len(changed)} book(s) uploaded.")


# ---------------- quotes without a reference (English) ----------------
#
# Brother Branham quotes the King James Bible word for word most of the time, often
# without naming the verse ("He made the heavens and earth…"). A run of words that is
# exactly in one verse (and in hardly any other) counts as a quote of that verse.

N = 6            # words in a run that are looked up
USE_NOUNS = True  # also quotes in his own word order (by the nouns); False = off
USE_QUOTES = False  # match quotes without a written reference at all (off: not good enough)
COMMON = 4       # a run found in more verses than this is too common ("and it came to pass")


def _words(text):
    return re.findall(r"[a-z0-9]+", text.lower().replace("’", "'").replace("'", ""))


# Short quotes: 4 words in a row (after leaving out "the", "a", "an" and a plural -s)
# that are in only ONE verse of the whole Bible, with enough real words in them
# ("created heaven and earth" -> Genesis 1:1, "faith cometh by hearing" -> Romans 10:17;
# not "power of the Holy Ghost", which is said everywhere).
_STOP = set("""the a an and or but of to in on at by for with from into unto upon as is was were be
been are am it its he him his she her they them their we us our you ye your thou thee thy i me my
that this these those there here then than so not no yea nay all any some every which who whom
whose what when where how why shall will would should could may might must can do did does done
have has had hath doth being let said say saith says come came go went get got one two up down out
over also even now very more much thing things man men day before after again because if thi tell
pass through saying against cast east west north south hear heard land""".split())
_GENERIC = set("""god jesu christ lord holy ghost spirit son father brother sister year old time may man
woman people world church life live living know believe great good make made give take see look
word thing way first second third one two three four five six seven eight nine ten hundred
thousand""".split())


def _short(words):
    out = []
    for w in words:
        if w in ("the", "a", "an"):
            continue
        if len(w) > 3 and w.endswith("s") and not w.endswith("ss"):
            w = w[:-1]
        out.append(w)
    return out


def _real_words(gram):
    return sum(1 for x in gram if x not in _STOP and x not in _GENERIC)


class QuoteFinder:
    def __init__(self, bible_folder: Path):
        books = json.loads((bible_folder / "books.json").read_text(encoding="utf-8"))
        self.verse_len = {}
        grams = {}
        short, starts = {}, set()
        for b in books:
            f = bible_folder / "kjv" / b["f"]
            if not f.exists():
                continue
            for c, chapter in enumerate(json.loads(f.read_text(encoding="utf-8"))["c"], 1):
                for v, text in enumerate(chapter, 1):
                    w = _words(text)
                    key = (b["n"], c, v)
                    self.verse_len[key] = len(w)
                    for i in range(len(w) - N + 1):
                        grams.setdefault(tuple(w[i:i + N]), set()).add(key)
                    s = _short(w)
                    for i in range(len(s) - 3):
                        g = tuple(s[i:i + 4])
                        short.setdefault(g, set()).add(key)
                        if i == 0:
                            starts.add(g)
        self.grams = {g: vs for g, vs in grams.items() if len(vs) <= COMMON}
        nouns_file = Path(__file__).with_name("kjv_nouns.json.gz")
        self.nouns = NounFinder(nouns_file) if USE_NOUNS and nouns_file.exists() else None
        # 3 real words, or 2 at the very start of the verse ("Jesus Christ the same yesterday").
        self.short = {g: next(iter(vs)) for g, vs in short.items()
                      if len(vs) == 1 and (_real_words(g) >= 3 or (_real_words(g) >= 2 and g in starts))}

    def find(self, text):
        """(book, chapter, verse) of each verse quoted in text (a long enough run of its
        exact words)."""
        w = _words(text)
        runs = {}  # verse -> [where its current run of matching words is, run length]
        found = set()
        for i in range(len(w) - N + 1):
            for key in self.grams.get(tuple(w[i:i + N]), ()):
                r = runs.get(key)
                if r and r[0] == i - 1:
                    r[0] = i
                    r[1] += 1
                else:
                    r = runs[key] = [i, N]
                if r[1] >= 8 or r[1] >= 0.5 * self.verse_len[key]:
                    found.add(key)
        s = _short(w)
        for i in range(len(s) - 3):
            key = self.short.get(tuple(s[i:i + 4]))
            if key:
                found.add(key)
        if self.nouns:
            found |= self.nouns.find(text)
        return found


# ---------------- quotes in his own word order (English) ----------------
#
# "The heavens and earth was created in the beginning": the verbs and little words are
# left out and only the nouns are compared (kjv_nouns.json.gz: the nouns of every KJV
# verse, found once with a language tagger). Words said close together (9 either side)
# quote a verse when they have at least 3 of its nouns, at least 2 of them (and half of
# its less common ones) not everyday words (God, Lord, man, …), and no other verse in the
# Bible has all of them — or every noun of a verse with 4 or more.
# so "Moses, Pharaoh and Egypt" (many verses) does not count, "beginning, God, heaven,
# earth" (only Genesis 1:1) does.

_NOT_NOUNS = set("""thou thee thy thine ye hast hath shalt art doth dost saith unto lo behold verily
o oh yea nay wilt canst didst wast shall let one none""".split())
_EVERYDAY = _GENERIC | set("""day thing man men land house hand heart way place name time child
children son daughter king servant people city word eye face voice jesus christ power fire glory
earth heaven truth faith grace love sin death blood light night prayer prophet good evil work
self yourself well while sake manner want right cause hold need part answer head foot body flesh
member mother year soul spirit gift healing trouble praise ear seed promise water bread tree
creature creator lie""".split())


WINDOW = 9  # the nouns of one quote are said close together (9 words either side)


class NounFinder:
    def __init__(self, path: Path):
        data = json.loads(gzip.decompress(path.read_bytes()).decode("utf-8"))
        self.forms = data["forms"]  # "heavens" -> "heaven"
        self.verses = {}
        self.index = {}
        for k, ns in data["verses"].items():
            b, c, v = (int(x) for x in k.split(":"))
            key = (b, c, v)
            ns = frozenset(n for n in ns if n not in _NOT_NOUNS and n not in _STOP)
            self.verses[key] = ns
            for n in ns:
                self.index.setdefault(n, set()).add(key)
        self._only = {}

    def _lemma(self, w):
        w = self.forms.get(w, w)
        if w not in self.index and len(w) > 3 and w.endswith("s") and not w.endswith("ss"):
            w = self.forms.get(w[:-1], w[:-1])
        return w

    def _only_verse(self, nouns):
        """The one verse that has all these nouns (None if none or several)."""
        hit = self._only.get(nouns)
        if hit is None and nouns not in self._only:
            sets = sorted((self.index[n] for n in nouns), key=len)
            both = set(sets[0])
            for st in sets[1:]:
                both &= st
                if len(both) < 2:
                    break
            hit = next(iter(both)) if len(both) == 1 else None
            self._only[nouns] = hit
        return hit

    def find(self, text):
        found = set()
        toks = [self._lemma(w) for w in _words(text)]
        for i, t in enumerate(toks):
            # The words around a less common noun (its quote is said close together).
            vs = self.index.get(t)
            if not vs or t in _EVERYDAY or len(vs) > 1500:
                continue
            window = set(toks[max(0, i - WINDOW + 1):i + WINDOW])
            for key in vs:
                if key in found:
                    continue
                nouns = self.verses[key]
                have = nouns & window
                if len(have) < 3:
                    continue
                real = {n for n in nouns if n not in _EVERYDAY}
                got = real & have
                # 2+ less common nouns and half of them; or every noun of a verse of 4+
                # ("beginning, God, heaven, earth").
                whole = have == nouns and len(nouns) >= 4
                if not whole and (len(got) < 2 or len(got) < 0.5 * len(real)
                                  or (len(got) < 3 and len(have) < 4)):
                    continue
                if self._only_verse(frozenset(have)) == key:
                    found.add(key)
        return found
