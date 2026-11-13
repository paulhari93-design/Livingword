"""Builds the search index (SQLite full-text search) that the app downloads, so that
searching words and sentences on the phone is instant from the first second.

publish_books.py calls sync_search() after uploading the messages. The index is a small
SQLite database:
    p     the full-text index of every paragraph (only the index, not the text itself)
    m     rowid -> (message code, paragraph number, dead)
    msgs  which version of each message is in the index
    meta  version, schema
    words every word with how often it is used (for the instant word list as you type)
It is gzip-compressed, base64-encoded and stored in Firestore in parts of < 1 MB:
    catalog/search_<lang>        {version, schema, chunks, bytes, n}
    search_<lang>/<version>_000  {z: "..."}   (part 0, 1, 2 ...)
The phone downloads it once; after that it adds a few new or corrected messages to its
copy by itself, and downloads it again only when many messages have changed.

The app (lib/data/search_db.dart) must use the same SCHEMA, TOKENIZE and search_text().
"""
import base64
import gzip
import hashlib
import json
import os
import re
import sqlite3
import tempfile

SCHEMA = 1
SMALL = 20  # (the app downloads the whole index again only after more than 25 changes)

# Tamil vowel signs and the virama (they belong inside a word), and ' (for "god's").
_TAMIL_SIGNS = "".join(chr(c) for c in list(range(0x0BBE, 0x0BC3)) + [0x0BC6, 0x0BC7, 0x0BC8]
                       + list(range(0x0BCA, 0x0BCE)) + [0x0BD7])
TOKENIZE = "unicode61 remove_diacritics 0 tokenchars '" + _TAMIL_SIGNS + "'''"


def search_text(s: str) -> str:
    """The text as it goes into the index: curly apostrophes made straight, an apostrophe
    kept only inside a word (god's), and the invisible joiners in Tamil words removed."""
    s = s.replace("‘", "'").replace("’", "'").replace("‌", "").replace("‍", "")
    return re.sub(r"'(?![^\W_])|(?<![^\W_])'", " ", s)


def add_word_list(db):
    """The table of words and how often each is used, worked out once here, so the app's
    word list (as you type the first letters) is instant even on slow phones."""
    db.execute("create virtual table temp.v using fts5vocab(main, p, row)")
    db.execute("create table words(term text primary key, cnt integer, doc integer) without rowid")
    db.execute("insert into words select term, cnt, doc from temp.v")
    db.execute("drop table temp.v")


def index_version(books: dict) -> str:
    h = hashlib.sha1(f"schema{SCHEMA}".encode())
    for code in sorted(books):
        h.update(f"{code}={books[code]['version']};".encode())
    return h.hexdigest()[:16]


def build(books: dict, path: str) -> int:
    """books: code -> {"version", "json"}. Writes the database to path; returns paragraphs."""
    if os.path.exists(path):
        os.remove(path)
    db = sqlite3.connect(path)
    db.execute(f"""create virtual table p using fts5(t, content='', tokenize="{TOKENIZE}")""")
    db.execute("create table m(rowid integer primary key, code text, para integer, dead integer default 0)")
    db.execute("create index m_code on m(code)")
    db.execute("create table msgs(code text primary key, version text)")
    db.execute("create table meta(k text primary key, v text)")
    rid = 0
    for code in sorted(books):
        b = books[code]
        paragraphs = json.loads(b["json"])["paragraphs"]
        for i, text in enumerate(paragraphs):
            rid += 1
            db.execute("insert into p(rowid, t) values(?, ?)", (rid, search_text(text)))
            db.execute("insert into m(rowid, code, para) values(?, ?, ?)", (rid, code, i))
        db.execute("insert into msgs(code, version) values(?, ?)", (code, b["version"]))
    db.execute("insert into meta values('version', ?)", (index_version(books),))
    db.execute("insert into meta values('schema', ?)", (str(SCHEMA),))
    db.commit()
    add_word_list(db)
    db.commit()
    db.execute("insert into p(p) values('optimize')")
    db.commit()
    db.execute("vacuum")
    db.close()
    return rid


def sync_search(db, lang: str, books: dict, dry_run: bool):
    """Builds and uploads the index for one language ('ta' or 'en') when it changed."""
    label = "Tamil" if lang == "ta" else "English"
    if not books:
        return
    try:
        sqlite3.connect(":memory:").execute("create virtual table t using fts5(x)")
    except sqlite3.OperationalError:
        print(f"Search index ({label}): SKIPPED - this Python's SQLite has no full-text search (FTS5).\n"
              "  Please install the newest Python from python.org, then run this again.")
        return
    version = index_version(books)
    meta_ref = db.document(f"catalog/search_{lang}")
    snap = meta_ref.get()
    old = (snap.to_dict() or {}) if snap.exists else {}
    if old.get("version") == version and old.get("schema") == SCHEMA:
        print(f"Search index ({label}): no change.")
        return
    # A few new or corrected messages: the phones add them to their copy of the index by
    # themselves (lib/data/search_db.dart), so the whole index is not made again each time.
    # It is made again once more than SMALL messages differ from the uploaded one.
    indexed = old.get("msgs")
    if old.get("schema") == SCHEMA and isinstance(indexed, dict):
        differ = sum(1 for c, b in books.items() if indexed.get(c) != b["version"])
        differ += sum(1 for c in indexed if c not in books)
        if differ <= SMALL:
            print(f"Search index ({label}): {differ} message(s) new or corrected since it was made - "
                  f"the phones add them by themselves (made again after more than {SMALL}).")
            return
    if dry_run:
        print(f"Search index ({label}): would be made again ({len(books)} messages).")
        return
    print(f"Search index ({label}): making it for {len(books)} messages...")
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, f"{lang}.db")
        paragraphs = build(books, path)
        raw = open(path, "rb").read()
    z = base64.b64encode(gzip.compress(raw, 9)).decode("ascii")
    size = 900_000
    parts = [z[i:i + size] for i in range(0, len(z), size)]
    col = db.collection(f"search_{lang}")
    for i, part in enumerate(parts):
        col.document(f"{version}_{i:03d}").set({"z": part})
    # The new parts are all there: now point the app to them.
    meta_ref.set({"version": version, "schema": SCHEMA, "chunks": len(parts),
                  "bytes": len(raw), "n": len(books), "paragraphs": paragraphs,
                  # which version of each message is in it (to count changes next time)
                  "msgs": {c: b["version"] for c, b in books.items()}})
    # Take away the parts of the old index.
    for doc in col.stream():
        if not doc.id.startswith(version + "_"):
            doc.reference.delete()
    print(f"Search index ({label}): uploaded ({len(raw) / 1e6:.1f} MB, "
          f"{len(z) / 1e6:.1f} MB to download, {len(parts)} parts).")


# ---------------- The Bible ----------------
#
# One index per language (bible_ta, bible_en), from assets/bible (Tamil) and
# assets/bible/kjv (English). Each verse is one row; its rowid says where it is:
#     book * 1_000_000 + chapter * 1_000 + verse     (e.g. John 3:16 = 43003016)
# Stored like the message index: catalog/search_bible_<lang> + search_bible_<lang>/<version>_000…

def _bible_version(folder, books) -> str:
    h = hashlib.sha1(f"bible-schema{SCHEMA}-words".encode())  # (-words: made again with the word list)
    for b in books:
        h.update((folder / b["f"]).read_bytes())
    return h.hexdigest()[:16]


def build_bible(folder, books, path: str) -> int:
    if os.path.exists(path):
        os.remove(path)
    db = sqlite3.connect(path)
    db.execute(f"""create virtual table p using fts5(t, content='', tokenize="{TOKENIZE}")""")
    db.execute("create table meta(k text primary key, v text)")
    n = 0
    for b in books:
        chapters = json.loads((folder / b["f"]).read_text(encoding="utf-8"))["c"]
        for c, verses in enumerate(chapters, 1):
            for v, text in enumerate(verses, 1):
                db.execute("insert into p(rowid, t) values(?, ?)",
                           (b["n"] * 1_000_000 + c * 1_000 + v, search_text(text)))
                n += 1
    db.execute("insert into meta values('schema', ?)", (str(SCHEMA),))
    db.commit()
    add_word_list(db)
    db.commit()
    db.execute("insert into p(p) values('optimize')")
    db.commit()
    db.execute("vacuum")
    db.close()
    return n


def _upload(db, name: str, version: str, raw: bytes, extra: dict):
    z = base64.b64encode(gzip.compress(raw, 9)).decode("ascii")
    size = 900_000
    parts = [z[i:i + size] for i in range(0, len(z), size)]
    col = db.collection(f"search_{name}")
    for i, part in enumerate(parts):
        col.document(f"{version}_{i:03d}").set({"z": part})
    db.document(f"catalog/search_{name}").set(
        {"version": version, "schema": SCHEMA, "chunks": len(parts), "bytes": len(raw), **extra})
    for doc in col.stream():
        if not doc.id.startswith(version + "_"):
            doc.reference.delete()
    return len(z), len(parts)


def sync_bible_search(db, bible_folder, dry_run: bool):
    """Builds and uploads the Bible search indexes (Tamil and English) when missing or changed."""
    try:
        sqlite3.connect(":memory:").execute("create virtual table t using fts5(x)")
    except sqlite3.OperationalError:
        print("Bible search index: SKIPPED - this Python's SQLite has no full-text search (FTS5).")
        return
    from pathlib import Path
    bible_folder = Path(bible_folder)
    books = json.loads((bible_folder / "books.json").read_text(encoding="utf-8"))
    for lang, folder, label in (("ta", bible_folder, "Tamil"), ("en", bible_folder / "kjv", "English")):
        name = f"bible_{lang}"
        version = _bible_version(folder, books)
        snap = db.document(f"catalog/search_{name}").get()
        old = (snap.to_dict() or {}) if snap.exists else {}
        if old.get("version") == version and old.get("schema") == SCHEMA:
            print(f"Bible search index ({label}): no change.")
            continue
        if dry_run:
            print(f"Bible search index ({label}): would be made.")
            continue
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, f"{name}.db")
            verses = build_bible(folder, books, path)
            raw = open(path, "rb").read()
        zlen, parts = _upload(db, name, version, raw, {"verses": verses})
        print(f"Bible search index ({label}): uploaded ({len(raw) / 1e6:.1f} MB, "
              f"{zlen / 1e6:.1f} MB to download, {parts} parts).")
