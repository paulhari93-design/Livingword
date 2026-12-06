"""MessageHub's Tamil messages number their paragraphs their own way (e.g. its 181 is VGR's
405). Those books are printed and in readers' hands, so the app keeps MessageHub's numbers;
the ¶ button beside த | EN lets a reader see VGR's English numbers instead.

How: MessageHub numbers a message's Tamil and English paragraphs the same way (its Tamil
181 is its English 181). Its English paragraph is found word for word in VGR's English
(messagehub_links.py), which tells VGR's numbers for it. A paragraph that holds several of
VGR's gets their range: "15-17". Unnumbered blocks (songs, a prayer) stay unnumbered.
Where MessageHub's English is not available, the Tamil-English paragraph matching of the
த/EN switch is used instead. Messages already numbered like VGR are left as they are.

The text is not changed at all (nor the .messagehub files): the VGR numbers go to the app
beside it, as "vn" (one per paragraph). To take the ¶ button away, set USE = False below and
publish again (a copy of the MessageHub folder is in APP_Books\\_Backup_Tamil_MessageHub_<date>).
"""
import re

# Owner's decision (4 Dec 2026): no ¶ button; each book keeps its own numbers.
USE = False

_NUM = re.compile(r"^(\d+)(?:-\d+)?\s\s?(.*)$", re.S)


def _vgr_numbers(en):
    """English paragraph -> the VGR number it is under (its own, or the one before it)."""
    out, cur = [], None
    for p in en:
        m = _NUM.match(p)
        if m:
            cur = int(m.group(1))
        out.append(cur)
    return out


def vgr_labels(ta, en, align, code=None, hub=None):
    """For each Tamil paragraph: VGR's number(s) for it ("405", "15-17"), or None (no number
    of its own, or the same as MessageHub's). None for the whole message when not needed."""
    if not USE or not ta or not en:
        return None
    idx = [i for i, p in enumerate(ta) if _NUM.match(p)]
    if not idx:
        return None
    nums = _vgr_numbers(en)
    old = [int(_NUM.match(ta[i]).group(1)) for i in idx]

    # 1) By MessageHub's English: (first, last) VGR number of each MessageHub paragraph.
    spans = {}
    if hub is not None and code and code in hub:
        try:
            for n, (a, b) in hub.block_spans(code, en).items():
                if nums[a] is not None:
                    spans[n] = (nums[a], nums[b] if nums[b] is not None else nums[a])
        except Exception:
            spans = {}
    # 2) Else (or for a paragraph not found there) by the த/EN matching.
    first = []
    for k, i in enumerate(idx):
        if old[k] in spans:
            first.append(spans[old[k]][0])
        elif align and len(align) == len(ta) and align[i] is not None and 0 <= align[i] < len(nums):
            first.append(nums[align[i]])
        else:
            first.append(None)

    # Already VGR's numbers (most agree): nothing to show.
    if sum(1 for o, n in zip(old, first) if n == o) >= 0.8 * len(idx):
        return None

    out = [None] * len(ta)
    for k, i in enumerate(idx):
        n = first[k]
        if n is None:
            continue
        nxt = next((first[j] for j in range(k + 1, len(idx)) if first[j] is not None), None)
        if old[k] in spans:
            last = max(n, spans[old[k]][1])
            if nxt is not None and nxt > n:
                last = min(last, nxt - 1)
        else:
            last = nxt - 1 if nxt is not None and nxt - 1 > n else n
        label = str(n) if last <= n else f"{n}-{last}"
        if label != str(old[k]):
            out[i] = label
    return out
