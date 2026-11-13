"""Remembers what publish_books.py already did, so a run only reads the files that are
new or changed since last time (and matches Tamil to English paragraphs only for
messages whose text changed).

Kept in Documents\\LivingWord_cache\\publish_cache.json.gz (on this PC only, not on GitHub).
A file counts as unchanged when its size and date are the same (or, if the date
changed, its content is the same). When the reading tools themselves are updated, the
cache is made again from scratch on the next run. publish_books.bat --full ignores it.
"""
import gzip
import hashlib
import json
from pathlib import Path

_HERE = Path(__file__).resolve().parent
CACHE_FILE = Path.home() / "Documents" / "LivingWord_cache" / "publish_cache.json.gz"
# The reading tools: if any of these change, everything is read again.
_TOOLS = ["docx_to_json.py", "messagehub_to_json.py", "vgr_book_to_json.py", "vgr_pdf_to_json.py",
          "vgr_tamil_pdf.py", "vgr_tamil_glyphs.json", "any_to_json.py", "align.py"]


def _tools_version():
    h = hashlib.sha1()
    for name in _TOOLS:
        p = _HERE / name
        if p.exists():
            h.update(name.encode() + p.read_bytes())
    return h.hexdigest()[:16]


def _sha(path):
    h = hashlib.sha1()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


class PublishCache:
    def __init__(self, use=True):
        self.version = _tools_version()
        self.files, self.aligns = {}, {}
        self.new_files, self.changed_files = [], []
        self.seen = set()
        self.read = 0
        self.first = True  # nothing remembered yet
        if use and CACHE_FILE.exists():
            try:
                data = json.loads(gzip.decompress(CACHE_FILE.read_bytes()).decode("utf-8"))
                if data.get("tools") == self.version:
                    self.files = data.get("files", {})
                    self.aligns = data.get("aligns", {})
                    self.first = not self.files
                else:
                    print("(The reading tools were updated: every file is read again this time.)")
            except Exception:
                pass

    def parse(self, f, kind, fn):
        """fn(f) -> (code, title, paragraphs, heading) or None; from the cache if f is unchanged."""
        from vgr_book_to_json import Paragraphs
        key = str(Path(f).resolve())
        self.seen.add(key)
        st = Path(f).stat()
        old = self.files.get(key)
        if old and old.get("kind") == kind:
            same = old["size"] == st.st_size and old["mtime"] == st.st_mtime_ns
            if not same and old["size"] == st.st_size and old.get("sha") == _sha(f):
                old["mtime"] = st.st_mtime_ns  # only the date changed (e.g. copied again)
                same = True
            if same:
                r = old["result"]
                if r is None:
                    return None
                paragraphs = Paragraphs(r[2])
                if r[4]:
                    paragraphs.heads = {int(i): lv for i, lv in r[4]}
                return r[0], r[1], paragraphs, r[3]
        (self.changed_files if old else self.new_files).append(Path(f).name)
        self.read += 1
        result = fn(f)
        heads = getattr(result[2], "heads", None) if result else None
        self.files[key] = {
            "kind": kind, "size": st.st_size, "mtime": st.st_mtime_ns, "sha": _sha(f),
            "result": None if result is None else
            [result[0], result[1], list(result[2]), result[3],
             [[i, lv] for i, lv in sorted(heads.items())] if heads else None],
        }
        return result

    def align(self, tamil, english, fn):
        key = hashlib.sha1(json.dumps([fn.__name__, tamil, english], ensure_ascii=False).encode("utf-8")).hexdigest()
        self.used_aligns = getattr(self, "used_aligns", set())
        self.used_aligns.add(key)
        if key not in self.aligns:
            self.aligns[key] = fn(list(tamil), list(english))
        return self.aligns[key]

    def report(self):
        if self.new_files and not self.changed_files and len(self.new_files) == self.read and self.first:
            print(f"First run with the memory: all {self.read} files were read once. "
                  "Next time only new or changed files are read.")
            return
        if self.new_files:
            print(f"New files since last time ({len(self.new_files)}): " + ", ".join(self.new_files[:20])
                  + (" …" if len(self.new_files) > 20 else ""))
        if self.changed_files:
            print(f"CHANGED files since last time ({len(self.changed_files)}): " + ", ".join(self.changed_files[:20])
                  + (" …" if len(self.changed_files) > 20 else ""))
        if not self.new_files and not self.changed_files:
            print("No file changed since last time (nothing read again).")

    def save(self):
        # Forget files that are gone and matches no longer used.
        self.files = {k: v for k, v in self.files.items() if k in self.seen}
        used = getattr(self, "used_aligns", set())
        self.aligns = {k: v for k, v in self.aligns.items() if k in used}
        try:
            CACHE_FILE.parent.mkdir(parents=True, exist_ok=True)
            data = {"tools": self.version, "files": self.files, "aligns": self.aligns}
            tmp = CACHE_FILE.with_suffix(".tmp")
            tmp.write_bytes(gzip.compress(json.dumps(data, ensure_ascii=False).encode("utf-8"), 6))
            tmp.replace(CACHE_FILE)
        except Exception as e:
            print(f"(Could not save the publish cache: {e})")
