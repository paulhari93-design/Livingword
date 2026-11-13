"""Questions And Answers messages: each question as its own paragraph, marked as a question.

In VGR's PDFs (English and Tamil) every question is printed in bold, starting with its
number ("236. What does this mean? Matthew 24:19: …"); the answer follows in the normal
type. The text readers (vgr_pdf_to_json / vgr_tamil_pdf) keep the words but not the bold,
so a question can end up inside the paragraph before it, or cut in two. Here the bold
lines are read again from the PDF, and in the message:
  * each question becomes one paragraph of its own (the words are not changed), and
  * it is marked as a question (heads level 4), so the app shows it in bold, lists it in
    the ☰ menu, and in "All Questions and Answers" (the answer: the paragraphs after it,
    up to the next question).
Kept apart from the readers, so changing it does not make publish_books read every file
again.
"""
import re

import pypdfium2 as pdfium

import vgr_pdf_to_json as en_pdf
import vgr_tamil_pdf as ta_pdf
from vgr_book_to_json import Paragraphs

QUESTION_LEVEL = 4
_START = re.compile(r"^(\d{1,4})\.\s*\S")


def _bold(tp, idxs):
    if not idxs:
        return False
    b = sum(1 for k in idxs if "Bold" in ta_pdf._font_name(tp, k))
    return b > 0.6 * len(idxs)


def _english_lines(path):
    """[(page, text, bold)] like vgr_pdf_to_json._lines, with whether the line is bold."""
    out = []
    doc = pdfium.PdfDocument(str(path))
    try:
        for pno, page in enumerate(doc):
            tp = page.get_textpage()
            n = tp.count_chars()
            if n <= 0:
                continue
            text = tp.get_text_range(0, n)
            i = 0
            for raw in re.split(r"(\r\n|\n)", text):
                if raw in ("\r\n", "\n"):
                    i += len(raw)
                    continue
                line = en_pdf.PUA_RE.sub("", raw).replace("￾", "-").replace("­", "-").strip()
                if line:
                    idxs = [k for k in range(i, min(n, i + len(raw))) if not raw[k - i].isspace()]
                    out.append((pno, line, _bold(tp, idxs)))
                i += len(raw)
    finally:
        doc.close()
    return out


def _tamil_lines(path):
    """[(page, text, bold)] like vgr_tamil_pdf._lines, with whether the line is bold."""
    out = []
    maps = ta_pdf._font_maps(path)
    doc = pdfium.PdfDocument(str(path))
    try:
        for pno, page in enumerate(doc):
            tp = page.get_textpage()
            n = tp.count_chars()
            if n <= 0:
                continue
            chars = [chr(ta_pdf.pdfium_c.FPDFText_GetUnicode(tp.raw, i)) for i in range(n)]
            breaks = [i for i, ch in enumerate(chars)
                      if ch == "\n" or (ch == "\r" and "Excelsior" not in ta_pdf._font_name(tp, i))]
            start = 0
            for end in breaks + [n]:
                pieces, idxs = [], []
                for idx in range(start, end):
                    ch = chars[idx]
                    if ch == "\n" or (ch == "\r" and "Excelsior" not in ta_pdf._font_name(tp, idx)) \
                            or ta_pdf.PUA_RE.match(ch):
                        continue
                    if ch in "￾­\u0002":
                        pieces.append("-")
                        continue
                    if ch != " " and not (0x0B80 <= ord(ch) <= 0x0BFF):
                        m = maps.get(ta_pdf._font_name(tp, idx))
                        if m:
                            ch = m.get(ch, ch)
                    if not ch.isspace():
                        idxs.append(idx)
                    pieces.append(ch)
                start = end + 1
                line = ta_pdf._fix_order("".join(pieces)).strip()
                if line:
                    out.append((pno, line, _bold(tp, idxs)))
    finally:
        doc.close()
    return out


def _is_running_head(line, first_on_page, pno, tamil):
    """The running header at the top of a page ("28 THE SPOKEN WORD", "<title> 3")."""
    if not first_on_page:
        return False
    if not tamil and en_pdf._is_header(line, pno):
        return True
    return bool(re.search(r"(^\d+\s)|(\s\d+$)", line)) and len(line) < 70 and not _START.match(line)


def questions_in_pdf(path, tamil):
    """[(number, text)] of the bold numbered questions, in order."""
    lines = _tamil_lines(path) if tamil else _english_lines(path)
    join = ta_pdf._join if tamil else en_pdf._join
    out = []
    cur = None
    last_page = -1
    for pno, text, bold in lines:
        first = pno != last_page
        last_page = pno
        if _is_running_head(text, first, pno, tamil):
            continue  # (a question may go on to the next page)
        m = _START.match(text)
        if bold and m:
            if cur:
                out.append(cur)
            cur = [int(m.group(1)), text]
        elif bold and cur:
            cur[1] = join(cur[1], text)
        elif cur:
            out.append(cur)
            cur = None
    if cur:
        out.append(cur)
    return [(n, " ".join(t.split())) for n, t in out]


def _pattern(text):
    """The question as it may appear in the message text: its lines may be in different
    paragraphs, with a space or a paragraph break between them."""
    parts = []
    for word in text.split(" "):
        w = "".join(re.escape(ch) + ("\n?" if ch in "—…-" else "") for ch in word)
        parts.append(w)
    return re.compile(r"[ \n]+".join(parts))


def mark_questions(paragraphs, questions):
    """Each question found in the paragraphs becomes a paragraph of its own, marked as a
    question. Returns (Paragraphs with .heads, how many questions were found)."""
    old_heads = dict(getattr(paragraphs, "heads", None) or {})
    stream = "\n".join(paragraphs)
    # Where each paragraph starts in the stream.
    starts, pos = [], 0
    for p in paragraphs:
        starts.append(pos)
        pos += len(p) + 1
    spans = []
    at = 0
    for _n, q in questions:
        m = _pattern(q).search(stream, at)
        if not m:
            continue
        spans.append((m.start(), m.end()))
        at = m.end()
    if not spans:
        return paragraphs, 0

    out = Paragraphs()
    heads = {}
    cut = 0  # stream position up to which text is placed

    def put(text, level=None):
        t = " ".join(text.replace("\n", " ").split()) if level else text.strip("\n ")
        if not t:
            return
        if level:
            heads[len(out)] = level
        out.append(t)

    def place_until(end):
        """The paragraphs (or pieces) between cut and end, as they are."""
        nonlocal cut
        k = 0
        while cut < end:
            # The paragraph that holds 'cut'.
            while k + 1 < len(starts) and starts[k + 1] <= cut:
                k += 1
            p_end = starts[k] + len(paragraphs[k])
            piece_end = min(end, p_end)
            piece = stream[cut:piece_end]
            if piece.strip():
                if cut == starts[k] and piece_end == p_end and k in old_heads:
                    heads[len(out)] = old_heads[k]
                out.append(" ".join(piece.split()) if not re.match(r"^\d+  ", piece) else
                           piece.split("  ", 1)[0] + "  " + " ".join(piece.split("  ", 1)[1].split()))
            cut = piece_end + 1 if piece_end == p_end else piece_end

    for s, e in spans:
        place_until(s)
        put(stream[s:e], QUESTION_LEVEL)
        cut = e
        # The rest of the paragraph the question ended in (if any) goes on as its own.
        if cut < len(stream) and stream[cut] in " ":
            cut += 1
    place_until(len(stream))
    out.heads = heads
    return out, len(spans)


def mark_from_pdf(path, parsed, tamil):
    """(code, title, paragraphs, heading) of a Questions And Answers PDF -> the same with
    the questions marked. Anything unexpected: the message as it was."""
    try:
        questions = questions_in_pdf(path, tamil)
        if not questions:
            return parsed
        paragraphs, found = mark_questions(parsed[2], questions)
        if found < len(questions):
            print(f"   {parsed[0]}: {found} of {len(questions)} questions found in the text")
        return (parsed[0], parsed[1], paragraphs, parsed[3])
    except Exception as e:
        print(f"   {parsed[0]}: questions not marked ({e})")
        return parsed
