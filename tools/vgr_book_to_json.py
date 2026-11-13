"""Read a book from Voice Of God Recordings (e.g. "BK-AGES An Exposition Of The Seven
Church Ages.pdf") into the app's format, word for word.

A VGR book has no paragraph numbers: a paragraph starts with an indented line. Centred
lines are headings (CHAPTER ONE / THE PATMOS VISION / Revelation 1:9-20 / John On Patmos)
and are kept as paragraphs of their own. The running header at the top of every page
(page number + title), the printer's line ("ENG. … REV #: 7"), the front pages (picture,
contents) and the copyright page at the end are left out.

    parse_vgr_book(path) -> (code, title, paragraphs, heading) or None
The code is taken from the file name: "BK-AGES …" -> BK-AGES.
"""
import re
import sys
from pathlib import Path

import pypdfium2 as pdfium

BOOK_RE = re.compile(r"^(?:ENG\s*)?(BK-[A-Z0-9]+)", re.I)

# Pages whose text can't be read (special fonts): the text as printed, typed in.
# key: (code, page number as printed in the PDF viewer)
FIXED_PAGES = {
    ("BK-AGES", 9): [
        "INTRODUCTION",
        "Though this volume will concern itself with various major doctrines (such as the "
        "Godhead, Water Baptism, etcetera) found in Revelation, chapters One through Three, its "
        "main theme is the setting forth of a detailed study of the Seven Church Ages. This is "
        "necessary in order to study and understand the rest of the Revelation, for out of the "
        "Ages come the Seals, and out of the Seals come the Trumpets, and out of the Trumpets "
        "come the Vials. Like the first burst of a Roman candle, the Church Ages come forth with "
        "a mighty initial illumination, without which there could be no further light. But once "
        "the brilliance of the Seven Church Ages is given by Divine revelation, light upon light "
        "follows, until the whole of the Revelation opens wide before our wondering eyes; and "
        "we, edified and purified by its Spirit, are made ready for His glorious appearing, even "
        "our Lord and Saviour, the One True God, Jesus Christ.",
        "This composition is set forth in the first person as it is a message from my heart to "
        "the hearts of the people.",
        "Particular pains have been taken to capitalize all names and titles, nouns and "
        "pronouns, etcetera, that relate to Godhead, and also the words Bible, Scripture, and "
        "the Word, as we hold this only proper in speaking of the majesty and Person of God and "
        "His Holy Word.",
        "I pray the blessing of God upon each reader; and may illumination by the Spirit of God "
        "be each one’s special portion.",
        "William Marrion Branham",
    ],
}


# Stray characters in the PDF that are not printed on the page.
TEXT_FIXES = {
    "TRTHE VOICE LIKE A TRUMPET": "THE VOICE LIKE A TRUMPET",
}


class Paragraphs(list):
    """The paragraphs, plus .heads: {paragraph index: level} for the headings
    (1 = chapter, 2 = side heading, 3 = the Bible reference under a chapter title)."""
    heads = None


_SCRIPTURE = re.compile(r"^(Revelation|வெளிப்படுத்தின விசேஷம்)\s+\d")
_CHAPTER = re.compile(r"^CHAPTER\b|அத்தியாயம்$")


def _levels(paragraphs, heads):
    out = {}
    for i in sorted(heads):
        t = paragraphs[i]
        if _SCRIPTURE.match(t):
            out[i] = 3
        elif _CHAPTER.search(t) or i == 0 or (i - 1 in out and out[i - 1] == 1 and _CHAPTER.search(paragraphs[i - 1])):
            out[i] = 1  # "CHAPTER ONE" and the chapter's title under it; the introduction
        else:
            out[i] = 2
    return out


def _heading_like(t):
    """English heading: ALL CAPITALS or Every Word Capitalised (not a line of a song)."""
    if t.rstrip().endswith((",", ";")):
        return False
    if t.upper() == t and re.search(r"[A-Z]", t):
        return True
    words = [w for w in re.findall(r"[A-Za-z][\w’']*", t)]
    return bool(words) and all(w[0].isupper() for w in words)


def _lines(page):
    """[(text, left, right, y_bottom)] for one page, in reading order."""
    tp = page.get_textpage()
    n = tp.count_chars()
    if n <= 0:
        return []
    text = tp.get_text_range(0, n)
    out = []
    i = 0
    for raw in re.split(r"(\r\n|\n)", text):
        if raw in ("\r\n", "\n"):
            i += len(raw)
            continue
        line = raw.replace("­", "\ufffe").rstrip()
        stripped = line.strip()
        if stripped:
            k0 = i + (len(raw) - len(raw.lstrip()))
            k1 = i + len(raw.rstrip()) - 1
            try:
                left = tp.get_charbox(k0, loose=True)[0]
                right = tp.get_charbox(k1, loose=True)[2]
                mid = min(i + len(raw) // 2, n - 1)
                bottom = tp.get_charbox(mid, loose=True)[1]
                from vgr_tamil_pdf import _font_name
                pick = range(k0, k1 + 1, max(1, (k1 - k0) // 8))
                italic = sum("Italic" in _font_name(tp, k) for k in pick) / len(pick)
            except Exception:
                left, right, bottom, italic = 0.0, 0.0, 0.0, 0.0
            out.append((stripped, left, right, bottom, italic))
        i += len(raw)
    return out


def _is_running_header(t):
    letters = re.sub(r"[^A-Za-z]", "", t)
    return bool(letters) and letters.upper() == letters and bool(re.match(r"^\d+\s", t) or re.search(r"\s\d+$", t))


def _join(a, b):
    if not a:
        return b
    if a.endswith("\ufffe"):
        return a[:-1] + b  # a word split with a hyphen at the end of the line
    if a.endswith(("—", "…", "-")):
        return a + b
    return a + " " + b


def parse_vgr_book(path):
    src = Path(path)
    m = BOOK_RE.match(src.stem)
    if not m:
        return None
    code = m.group(1).upper()
    title = re.sub(r"\s*VGR$", "", src.stem[m.end():].strip(" -_"), flags=re.I) or code
    try:
        doc = pdfium.PdfDocument(str(src))
    except Exception as e:
        print(f"SKIPPED {src.name}: cannot open ({e}).")
        return None
    pages = []
    for k, p in enumerate(doc):
        pages.append(_lines(p))
    doc.close()

    paragraphs = Paragraphs()
    heads = set()
    current = ""

    def flush():
        nonlocal current
        t = " ".join(current.replace("\ufffe", "-").split())
        t = TEXT_FIXES.get(t, t)
        if t:
            paragraphs.append(t)
        current = ""

    started = False
    for pno, pg in enumerate(pages, 1):
        if (code, pno) in FIXED_PAGES:
            flush()
            if not paragraphs:
                heads.add(0)  # INTRODUCTION
            paragraphs.extend(FIXED_PAGES[(code, pno)])
            started = True
            continue
        body = [l for l in pg if not l[0].startswith("ENG.")]
        joined = " ".join(l[0] for l in body)
        if "Copyright notice" in joined or "ALL RIGHTS RESERVED" in joined:
            break
        if not started:
            # Before the text begins (picture, contents): skip until the first chapter.
            if not any(re.match(r"^CHAPTER\s+ONE$", l[0]) for l in body):
                continue
            started = True
        if "Please view the picture" in joined:
            continue  # a page with a picture: the text goes on on the next page
        if body and _is_running_header(body[0][0]):
            body = body[1:]
        # A page printed twice in the PDF (pictures): keep the lines once.
        seen = set()
        body = [l for l in body if not ((l[0], round(l[1]), round(l[3])) in seen or seen.add((l[0], round(l[1]), round(l[3]))))]
        if not body:
            continue
        full = [l for l in body if l[2] - l[1] > 200]
        if not full:
            continue
        lm = min(l[1] for l in full)
        rm = max(l[2] for l in full)
        mid = (lm + rm) / 2
        prev_head = None
        for text, left, right, _y, italic in body:
            indent = left - lm
            centred = indent > 15 and abs((left + right) / 2 - mid) < 8 and right < rm - 15
            right_aligned = indent > 60 and abs(right - rm) < 4 and right - left < (rm - lm) * 0.6
            if centred or right_aligned:
                flush()
                up = text.upper() == text and re.search(r"[A-Z]", text)
                # "THE REVELATION OF" + "JESUS THE CHRIST": one heading.
                if (up and prev_head is not None and paragraphs and paragraphs[-1] == prev_head
                        and not text.startswith("CHAPTER") and not prev_head.startswith("CHAPTER")):
                    paragraphs[-1] = prev_head + " " + text
                else:
                    t = " ".join(text.split())
                    paragraphs.append(TEXT_FIXES.get(t, t))
                    if centred and _heading_like(paragraphs[-1]):
                        heads.add(len(paragraphs) - 1)
                prev_head = paragraphs[-1] if up else None
                continue
            prev_head = None
            # A side heading in italics on the left ("John On Patmos").
            if (italic >= 0.75 and right < rm - 30 and re.match(r"[A-Z0-9]", text) and len(text) < 70
                    and not current.rstrip().endswith(("—", "-", "\ufffe"))
                    and not re.search(r"[.,;:!?”’\")]$", text)):
                flush()
                paragraphs.append(" ".join(text.split()))
                heads.add(len(paragraphs) - 1)
                continue
            if indent > 6 or not current:
                flush()
                current = text
            else:
                current = _join(current, text)
        # A paragraph may go on on the next page.
    flush()
    if not paragraphs:
        print(f"SKIPPED {src.name}: no text found.")
        return None
    # A heading in capitals on a line of its own ("THE MESSAGE TO THE EPHESIAN CHURCH AGE").
    for i, t in enumerate(paragraphs):
        if (i not in heads and len(t) < 70 and t.upper() == t and re.search(r"[A-Z]{3}", t)
                and not re.search(r"[.,;:!?”’\")]$", t)):
            heads.add(i)
    paragraphs.heads = _levels(paragraphs, heads)
    heading = [{"k": "title", "t": title}, {"k": "info", "t": "William Marrion Branham"}]
    return code, title, paragraphs, heading


if __name__ == "__main__":
    for a in sys.argv[1:]:
        r = parse_vgr_book(a)
        if r:
            code, title, paras, heading = r
            print(code, "|", title, "|", len(paras), "paragraphs")


# ---------------- Tamil books (VGR's Tamil fonts) ----------------

TAMIL_FIXED_PAGES = {
    # The introduction is in plain Unicode with doubled vowel signs in the PDF: as printed.
    ("BK-AGES", 8): [
        "முன்னுரை",
        "இந்தத் தொகுப்பு தாமே பல்வேறு முக்கிய உபதேசங்களுடன் சம்பந்தப்பட்டதாக இருந்தாலும் "
        "(தேவத்துவம், தண்ணீர் ஞானஸ்நானம் போன்றவை) வெளிப்படுத்தின விசேஷத்தில் காணப்படுகிற "
        "அதிகாரங்கள் ஒன்று முதல் மூன்று வரை, இதனுடைய முக்கிய கருப்பொருள் ஏழு சபைக் "
        "காலங்களைப் பற்றிய ஒரு ஆழ்ந்த ஆராயுதலை முன்வைப்பதேயாகும். வெளிப்படுத்தலின் மற்ற "
        "பாகங்களை ஆய்ந்து புரிந்து கொள்ள இது அவசியமாயுள்ளது, ஏனென்றால் காலங்களிலிருந்து "
        "முத்திரைகள் தோன்றின, முத்திரைகளிலிருந்து எக்காளங்கள் தோன்றின, எக்காளங்களிலிருந்து "
        "கலசங்கள் தோன்றின. ஒரு ரோம மெழுகுவர்த்தியின் முதல் தீப்பிழம்பைப் போல, சபைக்காலங்கள் "
        "ஒரு வல்லமையான துவக்க வெளிச்சத்தோடு தோன்றின, அது இல்லாமல் கூடுதலான வெளிச்சம் இருக்க "
        "முடியாது. ஆனால் ஏழு சபைக் காலங்களின் பெருந்திறமையான வியாக்கியானம் தெய்வீக "
        "வெளிப்பாட்டினால் அளிக்கப்பட்டவுடன், வெளிப்படுத்தின விசேஷம் முழுவதும் நம்முடைய "
        "வியப்புக்குரிய கண்களுக்கு முன்பாக விரிவாய் திறக்கும் வரை; வெளிச்சத்தின் மேல் "
        "வெளிச்சம் தொடர்ந்து வருகிறது, நாம், அதன் ஆவியினாலே பக்திவிருத்தியடைந்து, "
        "சுத்திகரிக்கப்பட்டு, நம்முடைய கர்த்தரும் இரட்சகருமாகிய ஒரே உண்மையான தேவனாகிய இயேசு "
        "கிறிஸ்துவுக்கும், அவருடைய மகிமையான பிரசன்னமாகுதலுக்காக ஆயத்தமாக்கப்படுகிறோம்.",
        "இந்தத் தொகுப்பானது என்னுடைய இருதயத்திலிருந்து ஜனங்களின் இருதயங்களுக்கு "
        "அளிக்கப்படுகின்ற ஒரு செய்தியாயிருக்கிறபடியால், இது நேரடியாகப் பேசுவதாக "
        "அமைக்கப்பட்டிருக்கிறது.",
        "தேவத்துவத்திற்கு தொடர்புடைய எல்லாப் பெயர்கள், பட்டப்பெயர்கள், பெயர்ச் சொற்கள், "
        "பிரதிபெயர்கள் முதலியன, மற்றும் வேதாகம வசனங்கள், வேத வாக்கியம், வார்த்தையைப் பெரிய "
        "எழுத்துக்களில் காட்ட முக்கியத்துவம் கொடுக்கப்பட்டுள்ளது, மகத்துவத்தைக் குறித்தும், "
        "தேவனுடைய நபரைக் குறித்தும், அவருடைய பரிசுத்த வார்த்தையைக் குறித்தும் நாம் "
        "பேசுவதில் இது மட்டுமே சரியானது என்று நாங்கள் கருதுகிறோம்.",
        "ஒவ்வொரு வாசகரின் மேலும் தேவனுடைய ஆசீர்வாதம் வரத்தக்கதாகவும்; தேவனுடைய "
        "ஆவியானவரின் விளக்கப் பேரொளி ஒவ்வொருவருடைய விசேஷித்த பாகமாயிருக்கும்படிக்கும் நான் "
        "ஜெபிக்கிறேன்.",
        "William Marrion Branham",
    ],
    ("BK-AGES", 9): [],  # (on page 8 above)
}

TAMIL_BOOK_RE = re.compile(r"^(?:TAM\s*)?(BK-[A-Z0-9]+)", re.I)


def _tamil_lines(page, maps):
    """[(text, left, right, y)] for one page, the Tamil repaired (see vgr_tamil_pdf)."""
    import pypdfium2.raw as pdfium_c
    from vgr_tamil_pdf import PUA_RE as TPUA, _fix_order, _font_name
    tp = page.get_textpage()
    n = tp.count_chars()
    if n <= 0:
        return []
    chars = [chr(pdfium_c.FPDFText_GetUnicode(tp.raw, i)) for i in range(n)]
    out = []
    start = 0
    for end in [i for i, ch in enumerate(chars) if ch in "\r\n"] + [n]:
        pieces, idxs = [], []
        for idx in range(start, end):
            ch = chars[idx]
            if ch in "\r\n" or TPUA.match(ch):
                continue
            if ch in "\ufffe­\u0002":
                pieces.append("\ufffe")
                continue
            # (A plain "-" stays "-": in the bold headings the table took it for "0".)
            if ch not in " -" and not (0x0B80 <= ord(ch) <= 0x0BFF):
                m = maps.get(_font_name(tp, idx))
                if m:
                    ch = m.get(ch, ch)
            if not ch.isspace():
                idxs.append(idx)
            pieces.append(ch)
        start = end + 1
        line = _fix_order("".join(pieces)).strip()
        if line and idxs:
            try:
                left = tp.get_charbox(idxs[0], loose=True)[0]
                right = tp.get_charbox(idxs[-1], loose=True)[2]
                pick = idxs[:: max(1, len(idxs) // 9)]
                ys = sorted(tp.get_charbox(k, loose=True)[1] for k in pick)
                bottom = ys[len(ys) // 2]
                bold = sum("Bold" in _font_name(tp, k) for k in pick) / len(pick)
                italic = sum("Italic" in _font_name(tp, k) for k in pick) / len(pick)
            except Exception:
                left, right, bottom, bold, italic = 0.0, 0.0, 0.0, 0.0, 0.0
            out.append((line, left, right, bottom, bold, italic))
    return out


def _tamil_header(t):
    """Running header: "2 ஏழு சபைக் காலங்களின் வியாக்கியானம்" / "… வெளிப்படுத்துதல் 3"."""
    return len(t) < 80 and bool(re.match(r"^\d+\s+[^\d\s.]", t) or re.search(r"[^\d\s.:,]\s+\d+$", t))


def parse_vgr_tamil_book(path):
    from vgr_tamil_pdf import _font_maps
    src = Path(path)
    m = TAMIL_BOOK_RE.match(src.stem)
    if not m:
        return None
    code = m.group(1).upper()
    title = re.sub(r"\s*VGR(\s*TAMIL)?$", "", src.stem[m.end():].strip(" -_"), flags=re.I).strip() or code
    try:
        maps = _font_maps(src)
        doc = pdfium.PdfDocument(str(src))
    except Exception as e:
        print(f"SKIPPED {src.name}: cannot open ({e}).")
        return None

    paragraphs = Paragraphs()
    heads = set()
    current = ""

    def flush():
        nonlocal current
        t = " ".join(current.replace("\ufffe", "-").split())
        t = TEXT_FIXES.get(t, t)
        if t:
            paragraphs.append(t)
        current = ""

    started = False
    gap = 15.0  # usual distance between two lines
    for pno in range(1, len(doc) + 1):
        if (code, pno) in TAMIL_FIXED_PAGES:
            flush()
            if not paragraphs and TAMIL_FIXED_PAGES[(code, pno)]:
                heads.add(0)  # முன்னுரை
            paragraphs.extend(TAMIL_FIXED_PAGES[(code, pno)])
            started = True
            continue
        if not started:
            continue  # the pages before the introduction
        body = _tamil_lines(doc[pno - 1], maps)
        joined = " ".join(l[0] for l in body)
        if "பதிப்புரிமை" in joined or "Voice Of God Recordings" in joined:
            break  # the copyright page
        if "Printed to File" in joined:
            continue
        if any(l[0] == "1 2" for l in body) and any(l[0] == "3 4" for l in body):
            continue  # the page of pictures (eclipse): the text goes on on the next page
        if body and _tamil_header(body[0][0]):
            body = body[1:]
        full = [l for l in body if l[2] - l[1] > 200]
        if not full:
            continue  # a picture page
        lm = min(l[1] for l in full)
        rm = max(l[2] for l in full)
        mid = (lm + rm) / 2
        gaps = sorted(a[3] - b[3] for a, b in zip(body, body[1:]) if 5 < a[3] - b[3] < 40)
        if gaps:
            gap = gaps[len(gaps) // 2]
        prev = None  # (y, was a heading) of the line above
        italic_head_y = None  # y of an italic heading line just above
        for text, left, right, y, bold, italic in body:
            indent = left - lm
            centred = indent > 15 and abs((left + right) / 2 - mid) < 10 and right < rm - 15
            right_aligned = indent > 60 and abs(right - rm) < 4 and right - left < (rm - lm) * 0.6
            if centred or right_aligned:
                flush()
                t = " ".join(text.replace("\ufffe", "-").split())
                is_head = centred and bold > 0.8 and not t.endswith((",", ";"))
                last = len(paragraphs) - 1
                if (is_head and prev and prev[1] and last in heads and prev[0] - y < gap * 1.35
                        and not _CHAPTER.search(paragraphs[last]) and not _SCRIPTURE.match(t)
                        and not _SCRIPTURE.match(paragraphs[last])):
                    paragraphs[last] += " " + t  # a long heading on two lines
                else:
                    paragraphs.append(t)
                    if is_head:
                        heads.add(len(paragraphs) - 1)
                prev = (y, is_head)
                continue
            prev = (y, False)
            # A side heading in italics on the left ("பத்மு தீவில் யோவான்"), sometimes on
            # two lines ("4. அவருடைய சத்தம் … / போலிருந்தது").
            numbered = re.match(r"^\d+\.\s", text)
            if (italic >= 0.75 and (right < rm - 30 or numbered) and len(text) < 80
                    and not current.rstrip().endswith(("—", "-", "\ufffe"))
                    and not re.search(r"[.,;:!?”’\")]$", text)):
                flush()
                last = len(paragraphs) - 1
                if italic_head_y is not None and italic_head_y - y < gap * 1.35 and last in heads and not numbered:
                    paragraphs[last] += " " + " ".join(text.split())
                else:
                    paragraphs.append(" ".join(text.split()))
                    heads.add(len(paragraphs) - 1)
                italic_head_y = y
                continue
            italic_head_y = None
            if indent > 6 or not current:
                flush()
                current = text
            else:
                current = _join(current, text)
    flush()
    doc.close()
    if not paragraphs:
        print(f"SKIPPED {src.name}: no text found.")
        return None
    paragraphs.heads = _levels(paragraphs, heads)
    heading = [{"k": "title", "t": title}, {"k": "info", "t": "வில்லியம் மரியன் பிரன்ஹாம்"}]
    return code, title, paragraphs, heading
