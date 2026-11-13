"""A whole book published as its chapters: "An Exposition Of The Seven Church Ages"
(BK-AGES) becomes CAB-00 (Introduction) … CAB-10, each its own item in its series.
(Kept apart from vgr_book_to_json.py, so changing it does not make publish_books read
every file again.)"""
from vgr_book_to_json import Paragraphs, _CHAPTER
# "An Exposition Of The Seven Church Ages" is published as its chapters (CAB-00 the
# Introduction, CAB-01 … CAB-10), each its own item in the series, with its own
# Contents menu (its side headings).
CHAPTER_BOOKS = {
    "BK-AGES": ("CAB", [
        "Introduction",
        "The Revelation Of Jesus Christ",
        "The Patmos Vision",
        "The Ephesian Church Age",
        "The Smyrnaean Church Age",
        "The Pergamean Church Age",
        "The Thyatirean Church Age",
        "The Sardisean Church Age",
        "The Philadelphian Church Age",
        "The Laodicean Church Age",
        "A Resume Of The Ages",
    ]),
}


def split_chapters(parsed, english):
    """(code, title, paragraphs, heading) of a whole book -> the same for each chapter.
    Books not in CHAPTER_BOOKS come back as they are (one item)."""
    code, title, paragraphs, heading = parsed
    if code.upper() not in CHAPTER_BOOKS:
        return [parsed]
    prefix, en_titles = CHAPTER_BOOKS[code.upper()]
    heads = dict(getattr(paragraphs, "heads", None) or {})
    # Where each chapter starts: its "CHAPTER ONE" / "முதலாம் அத்தியாயம்" line.
    starts = [i for i, lv in sorted(heads.items())
              if lv == 1 and _CHAPTER.search(paragraphs[i].strip())]
    bounds = [0] + starts + [len(paragraphs)]
    if len(bounds) - 1 != len(en_titles):
        print(f"WARNING: {code}: found {len(bounds) - 1} parts, expected {len(en_titles)}; kept as one book")
        return [parsed]
    out = []
    for k in range(len(bounds) - 1):
        a, b = bounds[k], bounds[k + 1]
        # The chapter keeps its own heading lines at the top (INTRODUCTION / CHAPTER ONE +
        # its title, bold and centred as in the book); they also head its ☰ Contents.
        skip = a
        name = paragraphs[a + 1].strip() if k > 0 and heads.get(a + 1) == 1 else paragraphs[a].strip()
        if english:
            name = en_titles[k]
        ch_title = name if k == 0 else f"{k} - {name}"
        part = Paragraphs(paragraphs[skip:b])
        part.heads = {i - skip: lv for i, lv in heads.items() if skip <= i < b}
        out.append((f"{prefix}-{k:02d}", ch_title, part,
                    [{"k": "title", "t": ch_title}, {"k": "info", "t": title}]))
    return out
