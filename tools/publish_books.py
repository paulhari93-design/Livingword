"""Publish the books in APP_Books to Firebase, so they appear in the app.

What it does each time you run it:
  * converts every Word file in the APP_Books folder (Tamil),
  * converts every English message in APP_Books/English (from download_english.bat),
  * uploads only books that are NEW or CHANGED (corrected),
  * sends ONE phone notification for new books (corrections are silent),
  * uploads the Bible the first time (only if it isn't in Firebase yet).

Usage (publish_books.bat runs this for you):
    python tools/publish_books.py --books "<APP_Books folder>" --key "<service-account.json>"
Options:
    --dry-run      only show what would happen, upload nothing
    --no-notify    upload new books without sending a notification
    --remove CODE  take a book out of the app (e.g. --remove 53-0218)
    --remove-ta CODE  take only the Tamil message out (the English stays)
    --full         read every file again (normally only new / changed files are read)
"""
import argparse
import base64
import gzip
import hashlib
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from docx_to_json import parse_docx  # noqa: E402
from messagehub_to_json import parse_messagehub
from vgr_book_to_json import parse_vgr_book, parse_vgr_tamil_book
from book_chapters import split_chapters, CHAPTER_BOOKS
from qa_questions import mark_from_pdf as mark_questions
from vgr_pdf_to_json import parse_vgr_pdf  # noqa: E402
from vgr_tamil_pdf import parse_vgr_tamil_pdf  # noqa: E402
from align import align, align_numbers  # noqa: E402
from any_to_json import parse_any  # noqa: E402
from publish_cache import PublishCache  # noqa: E402

PROJECT = Path(__file__).resolve().parent.parent
TOPIC = "new_messages"


def compact(obj) -> str:
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":"))


def zipped(text: str) -> str:
    """The message JSON gzip-compressed and base64-encoded (about 4-6x smaller)."""
    return base64.b64encode(gzip.compress(text.encode("utf-8"), 9)).decode("ascii")


def version_of(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()[:16]


def connect(key_path: Path):
    import firebase_admin
    from firebase_admin import credentials, firestore

    if not key_path.exists():
        sys.exit(f"Key file not found: {key_path}\n"
                 "Put service-account.json in Documents\\livingword_keys (see the setup steps).")
    firebase_admin.initialize_app(credentials.Certificate(str(key_path)))
    return firestore.client()


def upload_bible_if_missing(db, dry_run: bool):
    meta = db.document("catalog/bible").get()
    if meta.exists:
        print("Bible: already in Firebase.")
        return
    bible = PROJECT / "assets" / "bible"
    books = json.loads((bible / "books.json").read_text(encoding="utf-8"))
    print(f"Bible: uploading {len(books)} Tamil + {len(books)} English books (first time only)...")
    if dry_run:
        return
    for b in books:
        for lang, folder in (("ta", bible), ("en", bible / "kjv")):
            data = json.loads((folder / b["f"]).read_text(encoding="utf-8"))
            text = compact({"c": data["c"]})
            db.document(f"bible_{lang}/{b['f'][:-5]}").set({"json": text})
        print(f"  {b['n']:>2}/66 {b['en']}")
    books_text = compact(books)
    db.document("catalog/bible").set({"version": version_of(books_text), "books": books_text})
    print("Bible: done.")


def send_notification(new_items, english=False):
    from firebase_admin import messaging

    if english and len(new_items) == 1:
        title = "Additional English message / கூடுதல் ஆங்கில செய்தி"
        body = f"{new_items[0]['code']}  {new_items[0]['title']}"
    elif english:
        title = f"{len(new_items)} Additional English messages"
        body = ", ".join(i["title"] for i in new_items[:3]) + ("…" if len(new_items) > 3 else "")
    else:
        # Tamil: "Newly translated" only for the ones you marked y; the rest are "Additional".
        nt = [i for i in new_items if i.get("nt")]
        if len(nt) == len(new_items):
            title = ("புதிதாக மொழிபெயர்க்கப்பட்ட தமிழ் செய்தி / Newly translated Tamil message"
                     if len(nt) == 1 else
                     f"{len(nt)} புதிதாக மொழிபெயர்க்கப்பட்ட தமிழ் செய்திகள் / Newly translated Tamil messages")
        elif not nt:
            title = ("கூடுதல் செய்தி / Additional message" if len(new_items) == 1 else
                     f"{len(new_items)} கூடுதல் செய்திகள் / Additional messages")
        else:
            title = (f"{len(nt)} புதிய மொழிபெயர்ப்பு, {len(new_items) - len(nt)} கூடுதல் செய்திகள் / "
                     f"{len(nt)} newly translated, {len(new_items) - len(nt)} additional")
        if len(new_items) == 1:
            body = f"{new_items[0]['code']}  {new_items[0]['title']}"
        else:
            body = ", ".join(i["title"] for i in new_items[:3]) + ("…" if len(new_items) > 3 else "")
    # Tamil news goes to English+Tamil readers; English news also to English-only readers.
    target = ({"condition": f"'{TOPIC}' in topics || '{TOPIC}_en' in topics"} if english
              else {"topic": TOPIC})
    msg = messaging.Message(
        **target,
        notification=messaging.Notification(title=title, body=body),
        data={"type": "new_message", "codes": ",".join(i["code"] for i in new_items)},
        android=messaging.AndroidConfig(priority="high"),
    )
    print("Notification sent:", messaging.send(msg))


def _part_starts(code, numbers, books):
    """Where each part of a message preached in parts begins, as paragraph positions:
    {"en": [...], "ta": [...]}. numbers: the paragraph number (VGR) each part starts at,
    e.g. [1, 405]. English: the paragraph with that number; Tamil: the first Tamil
    paragraph matched to it (or, without that, the paragraph with that number)."""
    out = {}
    en_at = None
    en = (books.get("en") or {}).get(code)
    if en:
        paras = json.loads(en["json"]).get("paragraphs", [])
        at, numbered = [], []
        for n in numbers:
            i = next((k for k, t in enumerate(paras) if re.match(r"^\s*%d\s" % n, t)), None)
            numbered.append(i)
            # The part's own title just before ("THE SPOKEN WORD IS THE ORIGINAL SEED 2"):
            # the part starts there.
            for b in range(i - 1, max(-1, i - 5), -1) if i else ():
                if re.match(r"^\s*\d+\s", paras[b]):
                    break
                letters = re.sub(r"[^A-Za-z]", "", paras[b])
                if len(letters) >= 3 and letters.upper() == letters:
                    i = b
                    break
            at.append(0 if n <= 1 else i)
        if all(x is not None for x in at):
            out["en"] = at
            # (Tamil: from the numbered paragraph - a title has no Tamil match.)
            en_at = [0 if n <= 1 else numbered[k] for k, n in enumerate(numbers)]
    ta = (books.get("ta") or {}).get(code)
    if ta:
        j = json.loads(ta["json"])
        paras, align = j.get("paragraphs", []), j.get("align")
        at = []
        for k, n in enumerate(numbers):
            i = None
            if n <= 1:
                i = 0
            elif align and en_at:
                # After the last Tamil paragraph matched to the part before.
                before = [t for t, e in enumerate(align) if e is not None and e < en_at[k]]
                i = before[-1] + 1 if before else None
                if i is not None and i >= len(paras):
                    i = None
                # Short lines (a song at the end of the part before) go with that part:
                # the part starts at the next numbered paragraph.
                if i is not None and not re.match(r"^\s*\d+\s", paras[i]):
                    for b in range(i, min(i + 4, len(paras))):
                        if re.match(r"^\s*\d+\s", paras[b]):
                            i = b
                            break
                        if len(paras[b]) > 60:
                            break
            if i is None:
                i = next((t for t, x in enumerate(paras) if re.match(r"^\s*%d\s" % n, x)), None)
            at.append(i)
        if all(x is not None for x in at):
            out["ta"] = at
    return out


def sync_series(db, dry_run: bool, titles: dict = None, books: dict = None):
    """series.json (next to the .bat files) -> catalog/series, when it changed.
    A series with "titles_start" (e.g. ["Question", "கேள்வி"]) gets every message whose
    English or Tamil title starts with one of them (titles: code -> [titles]), so new
    ones join it by themselves.
    A message preached in parts is listed once per part: "62-0318#1", "62-0318#2", with
    "parts": {"62-0318": [1, 405]} (the paragraph number each part starts at); the app
    opens each part at its own place ("at", worked out here for each language)."""
    path = Path(__file__).resolve().parent.parent / "series.json"
    if not path.exists():
        return
    data = json.loads(path.read_text(encoding="utf-8"))  # stops here if the file has a mistake
    for s in data:
        parts = s.get("parts")
        if parts and books:
            s["at"] = {}
            for code, numbers in parts.items():
                at = _part_starts(code, numbers, books)
                if at:
                    s["at"][code] = at
                else:
                    print(f"Series {s.get('en')}: the parts of {code} were not found.")
        starts = s.pop("titles_start", None)
        if starts and titles:
            found = {c for c, ts in titles.items()
                     if any(t.strip().lower().startswith(p.lower()) for t in ts for p in starts)}
            s["codes"] = sorted(set(s.get("codes", [])) | found)
    text = json.dumps(data, ensure_ascii=False, sort_keys=True)
    version = hashlib.sha1(text.encode("utf-8")).hexdigest()[:12]
    snap = db.document("catalog/series").get()
    if snap.exists and (snap.to_dict() or {}).get("version") == version:
        print("Series: no change.")
        return
    print(f"Series: {len(data)} series {'(dry run)' if dry_run else 'uploaded'}.")
    if not dry_run:
        db.document("catalog/series").set({"version": version,
                                           "json": json.dumps(data, ensure_ascii=False)})


def sync_language(db, local, catalog_path, collection, args, label):
    """Uploads new/changed books of one language. Returns (new, first_publish)."""
    cat_ref = db.document(catalog_path)
    snap = cat_ref.get()
    cloud = {i["code"]: i for i in (snap.to_dict() or {}).get("items", [])} if snap.exists else {}

    first_publish = not cloud
    new, changed, compress = [], [], []
    for code, b in local.items():
        if code not in cloud:
            new.append(b)
        elif args.force or cloud[code]["version"] != b["version"] or cloud[code]["title"] != b["title"]:
            changed.append(b)
        elif not cloud[code].get("z"):
            compress.append(b)  # already in the app, but not yet in the smaller (compressed) form
    out = {r.upper() for r in args.remove}
    if collection == "messages":  # Tamil only (the English stays)
        out |= {r.upper() for r in args.remove_ta}
    removing = [c for c in cloud if c.upper() in out]
    if args.prune:
        # Take out everything that is in the app but no longer in your folders.
        removing = sorted(set(removing) | (set(cloud) - set(local)))
    missing = sorted(set(cloud) - set(local) - set(removing))

    print(f"{label}:")
    for b in new:
        print(f"  NEW        {b['code']}  {b['title']}")
    for b in changed:
        print(f"  CORRECTED  {b['code']}  {b['title']}")
    if missing:
        print("  Note: in the app but not in your folder (kept): " + ", ".join(missing)
              + "\n        To take one out: remove_book.bat")
    for code in removing:
        print(f"  TO REMOVE  {code}  {cloud[code].get('title', '')}")
    if compress:
        print(f"  Making {len(compress)} messages smaller for download (no change for readers)...")
    if not new and not changed and not removing and not compress:
        print("  Nothing new or changed.")

    if args.dry_run:
        return [], first_publish

    # New Tamil messages: your own new translations are announced as "Newly translated
    # Tamil message"; anything else (other translators' books, VGR, ...) as "Additional message".
    if collection == "messages" and new and not first_publish and len(new) <= 20 and not args.no_notify:
        print()
        print("  Which of the NEW messages are newly translated (your new translation)?")
        print("  Type y and Enter for a new translation; just Enter = additional message.")
        for b in new:
            try:
                ans = input(f"    {b['code']}  {b['title']}  - newly translated? (y / Enter): ")
            except EOFError:
                ans = ""
            b["nt"] = ans.strip().lower() in ("y", "yes", "ஆம்")
        print()

    for b in new + changed:
        # Full text (read by older app versions) ...
        # A whole book (e.g. BK-AGES in Tamil, 3 MB) is too big for one Firestore document
        # (1 MB): it goes only in the compressed form below, which the app reads.
        big = len(b["json"].encode("utf-8")) > 900_000
        db.document(f"{collection}/{b['code']}").set(
            {"code": b["code"], "title": b["title"], "version": b["version"],
             "json": "" if big else b["json"]})
    for b in new + changed + compress:
        # ... and the compressed copy the app downloads now.
        db.document(f"{collection}_z/{b['code']}").set({"version": b["version"], "z": zipped(b["json"])})
        entry = {"code": b["code"], "title": b["title"], "version": b["version"], "z": True}
        if b.get("nt") or cloud.get(b["code"], {}).get("nt"):
            entry["nt"] = True  # announced as a newly translated Tamil message
        cloud[b["code"]] = entry
    for code in removing:
        del cloud[code]
        db.document(f"{collection}/{code}").delete()
        db.document(f"{collection}_z/{code}").delete()
        print(f"  REMOVED    {code}")
    if new or changed or removing or compress:
        items = sorted(cloud.values(), key=lambda i: i["code"])
        cat_ref.set({"items": items})
        print(f"  Uploaded. The app now has {len(items)} {label.lower()}.")
    return new, first_publish


# The Seven Seals (10 messages): in the app in VGR's Tamil, with MessageHub's copy beside
# it (APP_Books\_NotUsed_Tamil_MessageHub); the reader chooses (VGR / MH beside த | EN).
SEALS = {"63-0317M", "63-0317E", "63-0318", "63-0319", "63-0320", "63-0321", "63-0322",
         "63-0323", "63-0324M", "63-0324E"}
# Owner's decision (4 Dec 2026): the Seven Seals only in VGR's copy; no VGR / MH button.
SEALS_MH_COPY = False


def add_book(local, code, title, paragraphs, heading, name, extra=None):
    if code in local:
        print(f"WARNING: two files have code {code}; using {name}")
    data = {"code": code, "title": title, "heading": heading, "paragraphs": list(paragraphs)}
    # A book's headings (bold, centred, and the Contents menu in the app).
    heads = getattr(paragraphs, "heads", None)
    if heads:
        data["heads"] = [[i, level] for i, level in sorted(heads.items())]
    data.update(extra or {})
    text = compact(data)
    local[code] = {"code": code, "title": title, "json": text, "version": version_of(text)}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--books", required=True)
    ap.add_argument("--key", required=True)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--no-notify", action="store_true")
    ap.add_argument("--remove", action="append", default=[])
    ap.add_argument("--remove-ta", action="append", default=[],
                    help="take a Tamil message out of the app (the English stays), e.g. while it is proofread")
    ap.add_argument("--prune", action="store_true",
                    help="remove from the app every message that is not in your folders")
    ap.add_argument("--force", action="store_true", help="re-upload every book (silently)")
    ap.add_argument("--full", action="store_true",
                    help="read every file again (don't use what was remembered from last time)")
    args = ap.parse_args()
    # A book now published as its chapters: the old whole-book item leaves the app.
    args.remove += list(CHAPTER_BOOKS)
    # Files unchanged since the last run are taken from what was remembered (fast).
    cache = PublishCache(use=not args.full)

    folder = Path(args.books)
    if not folder.is_dir():
        sys.exit(f"Books folder not found: {folder}")

    # 1a) Tamil: the Word files in APP_Books
    tamil = {}
    tamil_parsed = []
    for f in sorted(folder.glob("*.docx")):
        if f.name.startswith("~$"):  # Word's temporary lock file while a document is open
            continue
        parsed = cache.parse(f, "docx", parse_docx)
        if not parsed:
            continue
        code, title, paragraphs, heading = parsed
        inside = [h["t"].strip("() ") for h in heading if h["k"] == "info"]
        inside = [t for t in inside if re.fullmatch(r"\d{2}-\d{4}[A-Za-z]?", t)]
        if inside and inside[0].upper() != code.upper():
            print(f"WARNING: {f.name}\n         file name says {code}, but the document says {inside[0]}."
                  f" Please check the file name.")
        tamil_parsed.append((code, title, paragraphs, heading, f.name, "word"))

    # 1b) English. First choice: VGR (APP_Books\English_VGR). For any message VGR does not
    #     have, the MessageHub copy (APP_Books\English) is used.
    english = {}
    en_paragraphs = {}
    en_sources = {"VGR": 0, "MessageHub": 0}
    en_hub_heads = {}  # code -> heading of the English MessageHub copy (for the place)
    for sub, source in (("English_VGR", "VGR"), ("English", "MessageHub")):
        en_folder = folder / sub
        if not en_folder.is_dir():
            continue
        for f in sorted(list(en_folder.glob("*.messagehub")) + list(en_folder.glob("*.htm*"))
                        + list(en_folder.glob("*.pdf"))):
            if f.suffix.lower() == ".pdf" and re.match(r"^(ENG\s*)?BK-", f.stem, re.I):
                parsed = cache.parse(f, "vgr_book", parse_vgr_book)  # a VGR book (e.g. BK-AGES), not a sermon
            elif f.suffix.lower() == ".pdf":
                code_m = re.match(r"^(\d{2}-\d{4}[A-Za-z]?)", f.stem)
                if code_m and code_m.group(1).upper() in en_paragraphs:
                    continue
                parsed = cache.parse(f, "vgr_pdf", parse_vgr_pdf)
                # Questions And Answers: each (bold) question its own paragraph, marked.
                if parsed and re.match(r"(?i)question", parsed[1]):
                    parsed = mark_questions(f, parsed, tamil=False)
            else:
                parsed = cache.parse(f, "messagehub", parse_messagehub)
                if parsed:
                    en_hub_heads[parsed[0].upper()] = parsed[3]  # its heading has the place
            if not parsed or parsed[0].upper() in en_paragraphs:
                continue
            # (A book published as its chapters, e.g. the Church Ages: CAB-00 … CAB-10.)
            for part in split_chapters(parsed, english=True):
                add_book(english, *part, f.name)
                en_paragraphs[part[0].upper()] = part[2]
            en_paragraphs[parsed[0].upper()] = parsed[2]
            en_sources[source] += 1
    if en_sources["VGR"]:
        print(f"English: {en_sources['VGR']} from VGR, {en_sources['MessageHub']} from MessageHub")

    # 1b2) Tamil, in this order: 1. your own Word files, 2. MessageHub (APP_Books\Tamil_MessageHub),
    #      3. VGR (APP_Books\Tamil_VGR). A message is taken from the first place that has it.
    have = {c.upper() for c, *_ in tamil_parsed}
    qa_codes = {c.upper() for c, b in english.items() if b["title"].lower().startswith("question")}
    for sub, source in (("Tamil_MessageHub", "MessageHub"), ("Tamil_VGR", "VGR")):
        ta_folder = folder / sub
        count = 0
        if not ta_folder.is_dir():
            continue
        # Any of: MessageHub (.messagehub/.htm), Word (.docx), text (.txt) or PDF (.pdf).
        found = []
        for pattern in ("*.messagehub", "*.htm*", "*.pdf", "*.docx", "*.txt"):
            found += [f for f in ta_folder.glob(pattern) if not f.name.startswith("~$")]
        for f in sorted(found):
            code_m = re.match(r"^(\d{2}-\d{4}[A-Za-z]?)", f.stem)
            if code_m and code_m.group(1).upper() in have:
                continue  # already taken from an earlier place in the order
            if sub == "Tamil_VGR" and f.suffix.lower() == ".pdf" and re.match(r"^(TAM\s*)?BK-", f.stem, re.I):
                parsed = cache.parse(f, "vgr_tamil_book", parse_vgr_tamil_book)  # a VGR book (e.g. BK-AGES), not a sermon
            elif sub == "Tamil_VGR" and f.suffix.lower() == ".pdf":
                parsed = cache.parse(f, "vgr_tamil_pdf", parse_vgr_tamil_pdf)  # VGR's own Tamil fonts
                if parsed and parsed[0].upper() in qa_codes:
                    parsed = mark_questions(f, parsed, tamil=True)
            else:
                parsed = cache.parse(f, "any", lambda x: parse_any(x, vgr_pdf=parse_vgr_tamil_pdf))
            # The code in the file name wins over the one written inside the file
            # (e.g. 52-0726.messagehub has "52-0725" in its heading by mistake).
            if parsed and code_m and code_m.group(1).upper() != parsed[0].upper():
                fixed, wrong = code_m.group(1).upper(), parsed[0]
                print(f"  {f.name}: code {wrong} inside the file, using {fixed} from its name")
                heading = [dict(h, t=fixed) if h.get("k") == "info" and h.get("t", "").upper() == wrong.upper() else h
                           for h in parsed[3]]
                parsed = (fixed, parsed[1], parsed[2], heading)
            if not parsed or parsed[0].upper() in have:
                continue
            # Your own files and VGR's sermons keep the English paragraph numbers;
            # MessageHub's don't (and a book has no numbers).
            book = re.match(r"^(TAM\s*)?BK-", f.stem, re.I)
            kind = "vgr" if sub == "Tamil_VGR" and not book else "messagehub"
            for code, title, paragraphs, heading in split_chapters(parsed, english=False):
                tamil_parsed.append((code, title, paragraphs, heading, f.name, kind))
                have.add(code.upper())
            have.add(parsed[0].upper())
            count += 1
        if count:
            print(f"Tamil: using {count} from {source} (for messages not found earlier in the order)")

    # 1b3) Read-along text: the 🔊 audio uses VGR's own Tamil text (the translation the
    #      interpreter read) whenever APP_Books\Tamil_VGR has it. The books keep the usual
    #      order (own Word file, then MessageHub, then VGR).
    tamil_alt = {}
    from_hub = {c.upper() for c, _, _, _, _, kind in tamil_parsed if kind != "vgr"}
    vgr_folder = folder / "Tamil_VGR"
    if vgr_folder.is_dir():
        for f in sorted(vgr_folder.glob("*.pdf")):
            code_m = re.match(r"^(\d{2}-\d{4}[A-Za-z]?)", f.stem)
            if not code_m or code_m.group(1).upper() not in from_hub:
                continue
            code = code_m.group(1).upper()
            try:
                parsed = cache.parse(f, "vgr_tamil_pdf", parse_vgr_tamil_pdf)
                if parsed and code in qa_codes:
                    parsed = mark_questions(f, parsed, tamil=True)
            except Exception as e:
                print(f"  {f.name}: could not read ({e})")
                continue
            if not parsed:
                continue
            en = en_paragraphs.get(code)
            extra = None
            if en:
                matched = cache.align(parsed[2], en, align_numbers)
                if matched is None:
                    matched = cache.align(parsed[2], en, align)
                extra = {"align": matched}
            add_book(tamil_alt, code, parsed[1], parsed[2], parsed[3], f.name, extra)
        if tamil_alt:
            print(f"Tamil: VGR text kept for the 🔊 read-along of {len(tamil_alt)} messages (the books keep their own text)")

    # 1c) Match Tamil paragraphs to English paragraphs (for the language switch)
    #     Your translations and VGR's: by paragraph number (they are the same as English).
    #     MessageHub: by the length and numbers in the text (its paragraphs differ).
    #     MessageHub's Tamil keeps its own (printed) paragraph numbers; VGR's English number
    #     of each paragraph goes with it, shown small above (hub_numbers.py).
    from hub_numbers import vgr_labels
    renumbered = 0
    seals_alt = 0
    hub = None  # MessageHub's English (for its numbers here, and its Bible links below)
    try:
        import messagehub_links
        if messagehub_links.DATA.exists():
            hub = messagehub_links.HubLinks(PROJECT / "assets" / "bible")
    except Exception as e:
        print(f"MessageHub's English not used ({e})")
    for code, title, paragraphs, heading, name, kind in tamil_parsed:
        en = en_paragraphs.get(code.upper())
        extra = None
        if en:
            matched = cache.align(paragraphs, en, align_numbers) if kind in ("word", "vgr") else None
            if matched is None:
                matched = cache.align(paragraphs, en, align)
            extra = {"align": matched}
            if kind == "messagehub" and code.upper() not in SEALS:
                labels = vgr_labels(paragraphs, en, matched, code, hub)
                if labels:
                    extra["vn"] = labels
                    renumbered += 1
            # The Seven Seals: only VGR's copy (MessageHub's copy is no longer sent with it).
            if SEALS_MH_COPY and code.upper() in SEALS:
                alt = folder / "_NotUsed_Tamil_MessageHub" / f"{code}.messagehub"
                other = cache.parse(alt, "messagehub", parse_messagehub) if alt.exists() else None
                if other and kind != "messagehub":
                    _c, o_title, o_paragraphs, o_heading = other
                    extra["alt"] = {"title": o_title, "heading": o_heading, "paragraphs": list(o_paragraphs),
                                    "align": cache.align(o_paragraphs, en, align)}
                    seals_alt += 1
        add_book(tamil, code, title, paragraphs, heading, name, extra)
    if renumbered:
        print(f"Tamil (MessageHub): {renumbered} messages can show VGR's paragraph numbers (the ¶ button)")
    if seals_alt:
        print(f"Seven Seals: {seals_alt} messages carry MessageHub's copy too (the VGR / MH button)")
    cache.report()
    cache.save()
    print(f"Found {len(tamil)} Tamil books in {folder}")
    print(f"Found {len(english)} English books")

    db = connect(Path(args.key))

    # 2) Compare with Firebase and upload what is new or corrected
    titles = {}
    for books_here in (tamil, english):
        for code, b in books_here.items():
            titles.setdefault(code, []).append(b["title"])
    sync_series(db, args.dry_run, titles, {"ta": tamil, "en": english})
    new_ta, first_ta = sync_language(db, tamil, "catalog/messages", "messages", args, "Messages")
    new_en, first_en = sync_language(db, english, "catalog/messages_en", "messages_en", args,
                                     "English messages")

    # 2b) The search index the app downloads (instant word and sentence search). Made from
    #     the messages exactly as they are in the app now.
    from search_index import sync_search
    for lang, books_here, path in (("ta", tamil, "catalog/messages"), ("en", english, "catalog/messages_en")):
        snap = db.document(path).get()
        items = (snap.to_dict() or {}).get("items", []) if snap.exists else []
        books = {i["code"]: books_here[i["code"]] for i in items
                 if i["code"] in books_here and books_here[i["code"]]["version"] == i["version"]}
        sync_search(db, lang, books, args.dry_run)
    # 2b') For each Bible verse, the message paragraphs that quote it ("Messages" on a
    #      verse in the app's Bible). Only the Bible books whose list changed are uploaded.
    #      With MessageHub's links (messagehub_links.py --extract, once): also the verses a
    #      paragraph speaks of without a reference, and the 🔗 beside those paragraphs.
    from verse_refs import sync_verse_refs
    if hub is not None:
        print("Bible links: MessageHub's links are used (matching new or changed messages ...)")
    for lang, books_here, path in (("en", english, "catalog/messages_en"), ("ta", tamil, "catalog/messages")):
        snap = db.document(path).get()
        items = (snap.to_dict() or {}).get("items", []) if snap.exists else []
        books = {i["code"]: books_here[i["code"]] for i in items if i["code"] in books_here}
        try:
            sync_verse_refs(db, lang, books, PROJECT / "assets" / "bible", args.dry_run, hub=hub,
                            en_books=english)
        except Exception as e:  # never stop a publish for this
            print(f"Bible verses quoted in the messages ({lang}): skipped ({e})")
    if hub is not None:
        hub.save()
    # 2b'') Where each message was preached (shown in the app's message list).
    from places import sync_places
    try:
        sync_places(db, english, tamil, en_hub_heads, args.dry_run)
    except Exception as e:  # never stop a publish for this
        print(f"Places: skipped ({e})")
    # 2b''') The audio player: VGR's recording of each message and when each paragraph starts.
    from audio_sync import sync_audio
    try:
        sync_audio(db, english, tamil, args.dry_run, books_folder=folder, tamil_alt=tamil_alt)
    except Exception as e:  # never stop a publish for this
        print(f"Audio: skipped ({e})")
    # 2c) The Bible's search indexes (made once; again only if the Bible files change).
    from search_index import sync_bible_search
    sync_bible_search(db, PROJECT / "assets" / "bible", args.dry_run)

    if args.dry_run:
        print("(dry run: nothing uploaded)")
        upload_bible_if_missing(db, dry_run=True)
        return

    upload_bible_if_missing(db, dry_run=False)

    # 3) Notifications for NEW books only (corrections stay silent).
    #    The very first upload of a language fills an empty app, so no notification then.
    if args.no_notify:
        return
    if len(new_ta) > 20:
        print(f"{len(new_ta)} new messages at once: no notification sent.")
    elif new_ta and first_ta:
        print("First upload: no notification sent (the app was empty).")
    elif new_ta:
        send_notification(new_ta)
    if len(new_en) > 20:
        print(f"{len(new_en)} new English messages at once: no notification sent.")
    elif new_en and first_en:
        print("First English upload: no notification sent.")
    elif new_en:
        send_notification(new_en, english=True)


if __name__ == "__main__":
    main()
