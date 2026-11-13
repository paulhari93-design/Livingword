"""Read a Tamil message from any of the file types you may put in the APP_Books folders:
Word (.docx), MessageHub (.messagehub / .htm), plain text (.txt) or PDF (.pdf).

    parse_any(path) -> (code, title, paragraphs, heading) or None

The code (e.g. 63-0320) is taken from the start of the file name, or else from the top
of the message ("64-02-05" is read as 64-0205).

Text and ordinary PDFs: the title is taken from the file name after the code if it is
there (e.g. "56-0121 உள் திரை.txt"), else from the first line. Everything before
paragraph 1 is the heading (title, date, place). Paragraphs are found by their numbers
(1. 2. 3. … also "48," "11-" or a number on its own line), which must follow in order,
so numbers inside the text (2 பேதுரு, years) are not mistaken for paragraph numbers.
The words are not changed.
"""
import re
from pathlib import Path

from docx_to_json import parse_docx
from messagehub_to_json import parse_messagehub

CODE_RE = re.compile(r"^(\d{2}-\d{4}[A-Za-z]?)")
DATE_CODE = re.compile(r"(\d{2})-(\d{2})-(\d{2})([A-Za-z]?)")
NUM = re.compile(r"^(?:\.\s*)?(\d{1,3})(?:[.,\-]\s*|\s+)(?=\S)|^(?:\.\s*)?(\d{1,3})\.?\s*$"
                 # or glued to the first word ("1நம்முடைய"), but not "2ம்" / "3வது" / "4ஆம்"
                 r"|^(\d{1,3})(?=[\u0B80-\u0BFF\[(“‘'\"])(?!ம்|வது|ஆம்|ல்|ம\s|-)")
PLACE_WORDS = ("அமெரிக்கா", "இந்தியானா", "கூடாரம்", "Jeffersonville", "Indiana")
MONTH_DATE = re.compile(r"^\S+\s+\d{1,2},\s*\d{4}\s*")


def parse_any(path, vgr_pdf=None):
    """vgr_pdf: the VGR Tamil PDF reader, used for PDFs whose text is not plain Unicode."""
    src = Path(path)
    ext = src.suffix.lower()
    if ext == ".docx":
        return parse_docx(src)
    if ext in (".messagehub", ".htm", ".html"):
        return parse_messagehub(src)
    if ext == ".txt":
        text = src.read_bytes().decode("utf-8-sig", errors="replace")
        return parse_text(text.splitlines(), src, joined=False)
    if ext == ".pdf":
        lines = _pdf_lines(src)
        if lines is not None:
            return parse_text(lines, src, joined=True)
        if vgr_pdf is not None:
            return vgr_pdf(src)  # VGR's own Tamil fonts
        print(f"SKIPPED {src.name}: the PDF's text could not be read.")
        return None
    return None


def _pdf_lines(src):
    """The lines of an ordinary PDF (Unicode Tamil text), without page numbers and the
    title repeated at the top of every page. None if the text isn't readable Tamil."""
    import pypdfium2 as pdfium
    try:
        doc = pdfium.PdfDocument(str(src))
        pages = []
        for page in doc:
            tp = page.get_textpage()
            pages.append(tp.get_text_range().replace("\r", "").split("\n"))
        doc.close()
    except Exception:
        return None
    text = "".join("".join(p) for p in pages)
    tamil = sum(1 for c in text if "஀" <= c <= "௿")
    letters = sum(1 for c in text if c.isalpha())
    if letters == 0 or tamil < 0.5 * letters:
        return None  # not plain Tamil text (e.g. VGR's special fonts)
    # Lines repeated on many pages (running title) and bare page numbers go.
    seen = {}
    for p in pages:
        for line in set(l.strip() for l in p if l.strip()):
            seen[line] = seen.get(line, 0) + 1
    repeated = {l for l, n in seen.items() if len(pages) >= 4 and n >= max(3, len(pages) // 3)}
    out = []
    for p in pages:
        for line in p:
            t = line.strip()
            if not t or t in repeated or re.fullmatch(r"[-–\s]*\d{1,4}[-–\s]*", t):
                continue
            out.append(t)
    return out


def parse_text(lines, src, joined):
    """lines: the text's lines. joined=True (PDF): a paragraph goes on over several lines
    until the next number; joined=False (text file): each line is a block of its own."""
    name = src.name
    lines = [" ".join(l.replace("\t", " ").split()) for l in lines]
    lines = [l for l in lines if l]
    if not lines:
        print(f"SKIPPED {name}: no text found.")
        return None

    # Where paragraph 1 starts: a line starting with 1, or "1." glued after the heading
    # on the first line ("ஷாலோம்64-01-121. அவரை…", "…அமெரிக்கா1.\tநன்றி…").
    start_line, start_col = None, 0
    for k, l in enumerate(lines[:12]):
        if k == 0:
            g = re.search(r"\d{2}-\d{2}-\d{2}[A-Za-z]?(?=1(?:[.\s]|$))", l)
            if g:
                start_line, start_col = 0, g.end()
                break
            g = re.search(r"(?<=[^\d\s])1(?:\.\s*)(?=\S)", l)
            if g:
                start_line, start_col = 0, g.start()
                break
        elif re.match(r"^1(?:[.,\-]\s*|\s+|$)", l) or re.match(r"^1(?=[\u0B80-\u0BFF\[(“‘])(?!ம்|வது|ஆம்)", l):
            start_line = k
            break
    if start_line is None:
        # No numbers: the first line is the heading, the rest is the text.
        start_line = 1 if len(lines) > 1 else 0
    head = lines[:start_line] + ([lines[0][:start_col]] if start_col else [])
    head_text = " ".join(head)
    body = ([lines[start_line][start_col:]] + lines[start_line + 1:]) if start_col else lines[start_line:]

    # Code: the file name, else "64-02-05" / "64-0205" at the top.
    m = CODE_RE.match(src.stem)
    if m:
        code = m.group(1).upper()
    else:
        d = DATE_CODE.search(head_text) or DATE_CODE.search(" ".join(lines[:3]))
        c2 = re.search(r"\d{2}-\d{4}[A-Za-z]?", head_text)
        if d:
            code = f"{d.group(1)}-{d.group(2)}{d.group(3)}{d.group(4).upper()}"
        elif c2:
            code = c2.group(0).upper()
        else:
            print(f"SKIPPED {name}: no code. Start the file name with the code, e.g. 63-0320.")
            return None

    # Title: the file name after the code, else the first line up to the date / English.
    rest = src.stem[len(m.group(1)):].strip(" -_") if m else ""
    if rest and re.search(r"[஀-௿]", rest) and not re.fullmatch(r"[_\W]+", rest):
        title = rest
    else:
        first = lines[0]
        cut = re.search(r"\d|[A-Z]{3,}", first)
        title = (first[:cut.start()] if cut and cut.start() > 0 else first).strip(" -–,.")
    title = title or code

    place = ""
    for l in head:
        if any(w in l for w in PLACE_WORDS):
            place = MONTH_DATE.sub("", re.sub(r"^.*?[A-Z]{3,}[A-Z\s']*", "", l)).strip(" .")
            break

    # Paragraph numbers, in order (a few may be missing in the source).
    blocks = []  # (number or None, text)
    last = 0
    pending = None
    for l in body:
        # A next number glued inside a line ("…விசுவாசமாயிரு 157. இங்கு…"): split there.
        pieces = []
        while True:
            g = re.search(r"(?<=\S)\s+(" + str(last + 1 + len(pieces)) + r")\.\s+(?=\S)", l)
            if not g:
                break
            pieces.append(l[:g.start()])
            l = l[g.start():].strip()
        for piece in pieces + [l]:
            mm = NUM.match(piece)
            n = None
            if mm:
                k = int(mm.group(1) or mm.group(2) or mm.group(3))
                if last < k <= last + 4:
                    n = k
            if n is not None:
                last = n
                textpart = piece[mm.end():].strip() if (mm.group(1) or mm.group(3)) else ""
                if not textpart:
                    pending = n
                    continue
                blocks.append([n, textpart])
            elif joined and blocks and pending is None:
                blocks[-1][1] += " " + piece  # the paragraph goes on
            else:
                blocks.append([pending, piece])
                pending = None
    paragraphs = [f"{n}  {t}" if n else t for n, t in blocks if t]
    if not paragraphs:
        print(f"SKIPPED {name}: no paragraphs found.")
        return None
    heading = [{"k": "title", "t": title}, {"k": "info", "t": code}]
    if place:
        heading.append({"k": "info", "t": place})
    return code, title, paragraphs, heading
