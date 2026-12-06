"""The messages' audio, for the app's audio player: VGR's English recordings for the
English text, VGR's Tamil recordings for the Tamil text (never the English voice under
the Tamil text).

For every message that has
  - a Whisper result  Documents\\VGR\\Whisper_English (or Whisper_Tamil)\\<code>.json, and
  - a recording on VGR's list  Documents\\VGR\\vgr_english_list.csv (or vgr_tamil_list.csv),
it works out when each paragraph and sentence of the app's text starts in the recording.

Uploads (English / Tamil)
  catalog/audio, catalog/audio_ta  {version, json}: code -> {u: VGR's audio link, d: seconds, b: bytes, v,
                                   h: 0 when the recording is offered without highlighting}
  audio/<code>, audio_ta/<code>    {v, t, s[, x]}: t = when each paragraph starts ("12.3,25.0,…");
                                   s = each sentence as paragraph.start.end.time ("0.3.39.1.1;…");
                                   x (Tamil, e: 1 in the catalog) = English and Tamil in turns:
                                   each part as English start,end,Tamil start,end ("0.00,9.1,0.00,10.4;…")
Only what changed is uploaded. The app downloads a recording only when the reader asks
for it (from VGR's own link). Also writes APP_Books\\_Audio_index.csv: which messages have audio.
"""
import base64
import csv
import difflib
import gzip
import hashlib
import urllib.parse
import json
import re
from pathlib import Path

VGR = Path.home() / "Documents" / "VGR"
CACHE = Path.home() / "Documents" / "LivingWord_cache" / "audio_sync_cache.json"  # skip unchanged ones
# Fewer of the text's words heard than this: the recording doesn't fit the text, leave it out.
# Tamil is stricter: when the app shows another translation (MessageHub, own Word file) than
# the one VGR's interpreter read, only about a fifth of the words match and the highlight
# would wander.
MIN_MATCH = {"en": 0.15, "ta": 0.30}


def _norm(w):
    # English: letters and digits; Tamil: its letters with their vowel signs.
    return re.sub(r"[^a-z0-9\u0B80-\u0BFF]", "", w.lower().replace("’", "'"))


def sentences(p):
    """(start, end) of each spoken sentence in paragraph text p (its number and [notes—Ed.]
    are not spoken: a note stays with its sentence)."""
    spans, depth, start, i = [], 0, 0, 0
    while i < len(p):
        ch = p[i]
        if ch == "[":
            depth += 1
        elif ch == "]":
            depth = max(0, depth - 1)
        elif ch in ".?!…" and depth == 0:
            j = i + 1
            while j < len(p) and p[j] in ".?!…\"”’)'":
                j += 1
            if j >= len(p) or p[j].isspace():
                spans.append((start, j))
                start = i = j
                continue
        i += 1
    if start < len(p):
        spans.append((start, len(p)))
    out = []
    for s_, e in spans:
        while s_ < e and p[s_].isspace():
            s_ += 1
        while e > s_ and p[e - 1].isspace():
            e -= 1
        if not out:  # the paragraph number is not highlighted
            m = re.match(r"\s*\d{1,4}[.)]?\s+", p[s_:e])
            if m:
                s_ += m.end()
        speak = re.sub(r"\[[^\]]*\]?", " ", p[s_:e])
        if not re.search(r"\w", speak):  # only a note: join the sentence before
            if out:
                out[-1] = (out[-1][0], e, out[-1][2])
            continue
        out.append((s_, e, speak))
    return out


def _packed(book):
    """A read-along text sent with the timings: the message JSON, gzip + base64."""
    return base64.b64encode(gzip.compress(book["json"].encode("utf-8"))).decode("ascii")


def _timed(cache, ck, wf, book, tag):
    """(t, s, match, duration) for one recording heard (wf) against one text (book),
    remembered in the cache under ck. None if the files cannot be read."""
    key = f"2:{tag}:{wf.stat().st_size}:{int(wf.stat().st_mtime)}:{book.get('version')}"
    c = cache.get(ck)
    if c and c.get("key") == key:
        return c["t"], c["s"], c["m"], c.get("d", 0)
    try:
        heard = json.load(open(wf, encoding="utf-8"))
        paragraphs = json.loads(book["json"])["paragraphs"]
    except Exception:
        return None
    starts, sents, match = timings(paragraphs, heard.get("words") or [])
    t = ",".join(f"{x:.1f}" for x in starts) if starts else ""
    # Each sentence: paragraph.start.end.time (start / end: letters in the paragraph).
    sl = ";".join(f"{p}.{a}.{b}.{x:.1f}" for p, a, b, x in sents) if sents else ""
    dur = int(heard.get("duration") or 0)
    cache[ck] = {"key": key, "t": t, "s": sl, "m": round(match, 3), "d": dur}
    return t, sl, match, dur


def _better(cache, ck, wf, book, alt_book, tag):
    """The text the 🔊 read-along follows: VGR's own (alt_book) whenever there is one and the
    voice follows it; else the books' text. (t, s, match, duration, the text used, True if
    VGR's own)."""
    lang = "en" if tag == "en" else "ta"
    if alt_book:
        ra = _timed(cache, ck + ":vgr", wf, alt_book, tag + "a")
        if ra and ra[0] and ra[2] >= MIN_MATCH[lang]:
            return (*ra, alt_book, True)
    r = _timed(cache, ck, wf, book, tag)
    return (*r, book, False) if r else None


def timings(paragraphs, words):
    """(start of each paragraph, [(paragraph, start, end, time) for each sentence], share of
    the text's words that were heard) — Whisper's words matched to the text."""
    sents = [(pi, s_, e, sp) for pi, p in enumerate(paragraphs) for (s_, e, sp) in sentences(p)]
    ref, owner = [], []
    for k, (pi, _, _, sp) in enumerate(sents):
        for w in re.sub(r"[—–-]+", " ", sp).replace("…", " ").split():
            n = _norm(w)
            if n:
                ref.append(n)
                owner.append(k)
    W = [w for w in words if _norm(w[2])]
    hyp = [_norm(w[2]) for w in W]
    if not ref or not hyp:
        return None, None, 0.0
    t_of = [None] * len(ref)
    for a, b, size in difflib.SequenceMatcher(None, ref, hyp, autojunk=False).get_matching_blocks():
        for i in range(size):
            t_of[a + i] = W[b + i][0]
    known = [i for i, t in enumerate(t_of) if t is not None]
    if not known:
        return None, None, 0.0
    t = list(t_of)
    for x, y in zip(known, known[1:]):  # words not heard: spread between their neighbours
        for i in range(x + 1, y):
            t[i] = t_of[x] + (t_of[y] - t_of[x]) * (i - x) / (y - x)
    for i in range(0, known[0]):
        t[i] = t_of[known[0]]
    for i in range(known[-1] + 1, len(ref)):
        t[i] = t_of[known[-1]]
    first = {}
    for i, o in enumerate(owner):
        first.setdefault(o, t[i])
    sent_t, last = [], 0.0
    for k in range(len(sents)):
        v = max(first.get(k, last), last)  # never go back in time
        sent_t.append(v)
        last = v
    starts, last = [None] * len(paragraphs), 0.0
    for k, (pi, *_rest) in enumerate(sents):
        if starts[pi] is None:
            starts[pi] = sent_t[k]
    for pi in range(len(paragraphs)):  # a paragraph with nothing spoken: where the one before was
        if starts[pi] is None:
            starts[pi] = last
        starts[pi] = max(starts[pi], last)
        last = starts[pi]
    return starts, [(pi, s_, e, sent_t[k]) for k, (pi, s_, e, _) in enumerate(sents)], len(known) / len(ref)


# English: VGR's English recordings; Tamil: VGR's Tamil recordings (the Tamil text in the
# app follows its own language's recording only — no English voice under Tamil text).
LANGS = {
    "en": dict(whisper=VGR / "Whisper_English", audio=VGR / "Audio_English",
               list=VGR / "vgr_english_list.csv", catalog="catalog/audio", docs="audio", label="Audio"),
    "ta": dict(whisper=VGR / "Whisper_Tamil", audio=VGR / "Audio_Tamil", switch=VGR / "Switch_Tamil",
               list=VGR / "vgr_tamil_list.csv", catalog="catalog/audio_ta", docs="audio_ta", label="Tamil audio"),
}


def _sync_lang(db, lang, books, dry_run, cache, alt=None):
    L = LANGS[lang]
    if not L["whisper"].is_dir() or not L["list"].exists():
        print(f"{L['label']}: no Whisper results yet ({L['whisper']}).")
        return {}
    links = {}
    for r in csv.DictReader(open(L["list"], encoding="utf-8-sig")):
        if r.get("Audio"):
            links[r["Code"].upper()] = r["Audio"]
    sizes = {}
    if L["audio"].is_dir():
        for f in L["audio"].iterdir():
            if f.suffix.lower() in (".m4a", ".mp3"):
                sizes[f.name.split(" ")[0].split(".")[0].upper()] = f.stat().st_size

    snap = db.document(L["catalog"]).get()
    old = {}
    if snap.exists:
        try:
            old = json.loads((snap.to_dict() or {}).get("json") or "{}")
        except Exception:
            old = {}

    index, uploads, poor = {}, [], []
    for wf in sorted(L["whisper"].glob("*.json")):
        code = wf.stem.upper()
        book = books.get(code) or books.get(wf.stem)
        if not book or code not in links:
            continue
        ck = code if lang == "en" else f"ta:{code}"
        # Read-along with VGR's own text when it follows the voice better than the book's
        # (MessageHub's) text (see publish_books 1b3).
        r = _better(cache, ck, wf, book, (alt or {}).get(code), lang)
        if r is None:
            continue
        t, sl, match, dur, book, alt_used = r
        alt_book = book if alt_used else None
        extra = {}
        if not t or match < MIN_MATCH[lang]:
            poor.append(code)
            if lang != "ta":
                continue
            # Tamil: the text shown is another translation than the one the interpreter
            # read (VGR has none of its own). The recording is still offered, to listen to
            # while reading, but nothing is lit and nothing follows (h: 0).
            t, sl, extra = "", "", {"h": 0}
        # Tamil heard with Brother Branham's English in turns: where each part's English
        # and Tamil start and end (Switch_Tamil\<code>.json, made from both recordings).
        x = ""
        sw = L.get("switch")
        if sw and (sw / f"{code}.json").exists():  # (also for those offered without highlighting)
            try:
                x = json.load(open(sw / f"{code}.json", encoding="utf-8")).get("x") or ""
            except Exception:
                x = ""
            if x:
                extra = {**extra, "e": 1}
        if alt_book and t:
            extra = {**extra, "a": 1}
        v = hashlib.sha1((t + sl + links[code] + str(extra) + x + (book.get("version") if alt_book and t else "")).encode()).hexdigest()[:10]
        index[code] = {"u": links[code], "d": dur, "b": sizes.get(code, 0), "v": v, **extra}
        if (old.get(code) or {}).get("v") != v:
            uploads.append((code, {"v": v, "t": t, "s": sl, **({"x": x} if x else {}),
                                   **({"p": _packed(book)} if alt_book and t else {})}))

    # Tamil: VGR recordings of messages with no Tamil text in the app yet are still offered,
    # to listen to (h: 0), under their Tamil name from VGR's list (n).
    if lang == "ta":
        names = {}
        for r in csv.DictReader(open(L["list"], encoding="utf-8-sig")):
            names[r["Code"].strip().upper()] = (r.get("Title") or "").strip()
        for code in sorted(links):
            if code in index or (books.get(code) or books.get(code.lower())):
                continue
            dur = 0
            wf = L["whisper"] / f"{code}.json"
            if wf.exists():
                try:
                    dur = int(json.load(open(wf, encoding="utf-8")).get("duration") or 0)
                except Exception:
                    dur = 0
            extra = {"h": 0, "n": names.get(code) or code}
            v = hashlib.sha1((links[code] + str(extra)).encode()).hexdigest()[:10]
            index[code] = {"u": links[code], "d": dur, "b": sizes.get(code, 0), "v": v, **extra}
            if (old.get(code) or {}).get("v") != v:
                uploads.append((code, {"v": v, "t": "", "s": ""}))

    text = json.dumps(index, separators=(",", ":"), sort_keys=True)
    version = hashlib.sha1(text.encode()).hexdigest()[:12]
    same = snap.exists and (snap.to_dict() or {}).get("version") == version
    if poor:
        print(f"{L['label']}: {'offered without highlighting' if lang == 'ta' else 'left out'}"
              f" (recording doesn't match the text well): {', '.join(poor[:10])}"
              f"{' …' if len(poor) > 10 else ''}")
    if same and not uploads:
        print(f"{L['label']}: no change ({len(index)} messages).")
        return index
    mixed = sum(1 for v in index.values() if v.get("e"))
    print(f"{L['label']}: {len(index)} messages, {len(uploads)} new or changed"
          f"{f', {mixed} with English in turns' if mixed else ''}{' (dry run)' if dry_run else ''}.")
    if dry_run:
        return index
    batch, n = db.batch(), 0
    for code, data in uploads:
        batch.set(db.document(f"{L['docs']}/{code}"), data)
        n += 1
        if n % 400 == 0:
            batch.commit()
            batch = db.batch()
    batch.commit()
    db.document(L["catalog"]).set({"version": version, "json": text})
    return index


def _write_index(english, tamil, en_index, ta_index, books_folder):
    """APP_Books\\_Audio_index.csv: every message in the app, and whether it has audio."""
    if not books_folder:
        return
    codes = sorted({c.upper() for c in english} | {c.upper() for c in tamil})
    path = Path(books_folder) / "_Audio_index.csv"
    try:
        with open(path, "w", encoding="utf-8-sig", newline="") as f:
            w = csv.writer(f)
            w.writerow(["No.", "Code", "Title", "English text", "English audio", "Tamil text", "Tamil audio"])
            for i, c in enumerate(codes, 1):
                title = (tamil.get(c) or english.get(c) or {}).get("title", "")
                w.writerow([i, c, title, "yes" if c in english else "", "yes" if c in en_index else "",
                            "yes" if c in tamil else "", "yes" if c in ta_index else ""])
        print(f"Audio index: {path.name} ({len(en_index)} English, {len(ta_index)} Tamil with audio).")
    except PermissionError:
        print(f"Audio index: could not write {path.name} (is it open in Excel?)")


MERGED = VGR / "Audio_EN_TA_Merged"


def _update_merged_index(idx_file):
    """New recordings put in Audio_EN_TA_Merged (named by code, e.g. 63-0322.mp3) are added
    to _index.json with their length and size; changed ones are measured again."""
    try:
        files = json.load(open(idx_file, encoding="utf-8"))
    except Exception:
        files = {}
    changed = []
    for f in sorted(MERGED.rglob("*")):  # (also in sub-folders, e.g. Sent\\)
        if "_orig" in f.parts:
            continue
        m = re.fullmatch(r"(\d\d-\d{4}[A-Za-z]?)\.(mp3|m4a)", f.name, re.I)
        if not m:
            continue
        code, size = m.group(1).upper(), f.stat().st_size
        old = files.get(code)
        if old and old.get("bytes") == size:
            continue
        try:
            import av
            with av.open(str(f)) as c:
                seconds = round(c.duration / 1_000_000) if c.duration else 0
        except Exception as e:
            print(f"English + Tamil (merged): could not read {f.name} ({e})")
            continue
        files[code] = {"file": f.name, "seconds": seconds, "bytes": size}  # (on Cloudflare: just the name)
        changed.append(code)
    if changed:
        json.dump(files, open(idx_file, "w", encoding="utf-8"), indent=0, sort_keys=True)
        print(f"English + Tamil (merged): new or changed on this PC: {', '.join(changed)}"
              " (remember to upload them to Cloudflare too)")
    return files


def _sync_merged(db, tamil, dry_run, cache=None, alt=None):
    """English + Tamil already put together in turns (one file per message), kept on our
    own storage (Cloudflare R2): catalog/audio_mx {version, json}: code -> {u, d, b, v, h: 0}.
    Needs Audio_EN_TA_Merged\\_index.json (code -> file, seconds, bytes) and
    _base_url.txt (the bucket's public link, e.g. https://pub-xxxx.r2.dev).
    Only messages that are in the app in Tamil."""
    idx_file, base_file = MERGED / "_index.json", MERGED / "_base_url.txt"
    if not base_file.exists():
        print("English + Tamil (merged): not set up yet (no _base_url.txt).")
        return {}
    base = base_file.read_text(encoding="utf-8").strip().rstrip("/")
    files = _update_merged_index(idx_file)
    have = {c.upper() for c in tamil}
    # Messages with no Tamil text in the app yet: listed by their Tamil name (from VGR's list).
    names = {}
    try:
        for row in csv.DictReader(open(LANGS["ta"]["list"], encoding="utf-8-sig")):
            names[row["Code"].strip().upper()] = row["Title"].strip()
    except Exception:
        pass
    # Read-along: Whisper_Merged\<code>.json (from the GPU) matched to the Tamil text, like
    # VGR's Tamil recordings. The English parts and the intro simply match nothing. Those
    # that follow the text get timings (audio_mx/<code>); the others are listening only.
    cache = {} if cache is None else cache
    snap = db.document("catalog/audio_mx").get()
    old = {}
    if snap.exists:
        try:
            old = json.loads((snap.to_dict() or {}).get("json") or "{}")
        except Exception:
            old = {}
    whisper = VGR / "Whisper_Merged"
    index, uploads, timed = {}, [], 0
    for code, f in sorted(files.items()):
        code = code.upper()
        url = f"{base}/{urllib.parse.quote(f['file'])}"
        t, sl = "", ""
        wf, book = whisper / f"{code}.json", tamil.get(code)
        alt_book = None
        if book and wf.exists():
            # VGR's own text when it follows the voice better than the book's (MessageHub's).
            r = _better(cache, f"mx:{code}", wf, book, (alt or {}).get(code), "mx")
            match = 0
            if r:
                t, sl, match, _, book, alt_used = r
                alt_book = book if alt_used else None
            if not t or match < MIN_MATCH["ta"]:
                t, sl = "", ""
        use_alt = bool(alt_book and t)
        v = hashlib.sha1((url + t + sl + (book.get("version") if use_alt else "")).encode()).hexdigest()[:10]
        entry = {"u": url, "d": int(f["seconds"]), "b": int(f["bytes"]), "v": v}
        if t:
            timed += 1
            if use_alt:
                entry["a"] = 1
            if (old.get(code) or {}).get("v") != v:
                uploads.append((code, {"v": v, "t": t, "s": sl, **({"p": _packed(book)} if use_alt else {})}))
        else:
            entry["h"] = 0
        if code not in have:
            if not names.get(code):
                continue
            entry["n"] = names[code]
        index[code] = entry
    if uploads and not dry_run:
        batch, n = db.batch(), 0
        for code, data in uploads:
            batch.set(db.document(f"audio_mx/{code}"), data)
            n += 1
            if n % 400 == 0:
                batch.commit()
                batch = db.batch()
        batch.commit()
    text = json.dumps(index, separators=(",", ":"), sort_keys=True)
    version = hashlib.sha1(text.encode()).hexdigest()[:12]
    if snap.exists and (snap.to_dict() or {}).get("version") == version:
        print(f"English + Tamil (merged): no change ({len(index)} messages, {timed} read along).")
        return index
    print(f"English + Tamil (merged): {len(index)} messages, {timed} read along"
          f"{f', {len(uploads)} new timings' if uploads else ''}{' (dry run)' if dry_run else ''}.")
    if not dry_run:
        db.document("catalog/audio_mx").set({"version": version, "json": text})
    return index


def sync_audio(db, english, tamil, dry_run, books_folder=None, tamil_alt=None):
    try:
        cache = json.load(open(CACHE, encoding="utf-8"))
    except Exception:
        cache = {}
    en_index = _sync_lang(db, "en", english, dry_run, cache)
    ta_index = _sync_lang(db, "ta", tamil, dry_run, cache, alt=tamil_alt)
    try:
        _sync_merged(db, tamil, dry_run, cache, alt=tamil_alt)
    except Exception as e:
        print(f"English + Tamil (merged): skipped ({e})")
    try:
        CACHE.parent.mkdir(parents=True, exist_ok=True)
        json.dump(cache, open(CACHE, "w", encoding="utf-8"))
    except Exception:
        pass
    _write_index(english, tamil, en_index, ta_index, books_folder)
