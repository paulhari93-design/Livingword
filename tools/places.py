"""Where each message was preached, short (e.g. "Oakland CA", "Zurich, Switzerland"),
shown in the app's message list. Uploaded as catalog/places {version, json}, only when
it changes. Taken from the heading of the English message (VGR), else from the Tamil
heading (MessageHub), translating Tamil place names with the pairs both languages have."""
import hashlib
import json
import re

US = {
    "alabama": "AL", "alaska": "AK", "arizona": "AZ", "arkansas": "AR", "california": "CA",
    "colorado": "CO", "connecticut": "CT", "delaware": "DE", "florida": "FL", "georgia": "GA",
    "hawaii": "HI", "idaho": "ID", "illinois": "IL", "indiana": "IN", "iowa": "IA",
    "kansas": "KS", "kentucky": "KY", "louisiana": "LA", "maine": "ME", "maryland": "MD",
    "massachusetts": "MA", "michigan": "MI", "minnesota": "MN", "mississippi": "MS",
    "missouri": "MO", "montana": "MT", "nebraska": "NE", "nevada": "NV", "new hampshire": "NH",
    "new jersey": "NJ", "new mexico": "NM", "new york": "NY", "north carolina": "NC",
    "north dakota": "ND", "ohio": "OH", "oklahoma": "OK", "oregon": "OR", "pennsylvania": "PA",
    "rhode island": "RI", "south carolina": "SC", "south dakota": "SD", "tennessee": "TN",
    "texas": "TX", "utah": "UT", "vermont": "VT", "virginia": "VA", "washington": "WA",
    "west virginia": "WV", "wisconsin": "WI", "wyoming": "WY", "puerto rico": "PR",
    "dc": "DC", "district of columbia": "DC",
}
CANADA = {
    "alberta": "AB", "british columbia": "BC", "manitoba": "MB", "new brunswick": "NB",
    "newfoundland": "NL", "nova scotia": "NS", "ontario": "ON", "quebec": "QC",
    "saskatchewan": "SK", "prince edward island": "PE",
}


def _state(word, table):
    w = word.strip().strip(".").strip()
    if w.upper() in table.values():
        return w.upper()
    return table.get(w.lower())


def short_place(place):
    """'Oakland Municipal Auditorium, Oakland, California U.S.A.' -> 'Oakland CA'."""
    p = re.sub(r"\s+", " ", (place or "")).strip(" ,.")
    if not p or p.lower() == "unknown" or not re.search(r"[A-Za-z]", p) or re.match(r"^\d{2}-\d{4}", p):
        return ""
    country = None
    m = re.search(r"[,\s]*\b(U\.?\s?S\.?\s?A\.?|United States)$", p, re.I)
    if m:
        country, p = "us", p[:m.start()]
    else:
        m = re.search(r"[,\s]*\bCanada$", p, re.I)
        if m:
            country, p = "ca", p[:m.start()]
    parts = [x.strip(" .") for x in p.split(",") if x.strip(" .")]
    if not parts:
        return ""
    if country is None:
        # Maybe "Chicago, Illinois" (no country); else a city abroad: "Zurich, Switzerland".
        if _state(parts[-1], US):
            country = "us"
        else:
            return ", ".join(x for x in parts[-2:] if x.lower() != "unknown")
    table = US if country == "us" else CANADA
    last = parts[-1]
    st = _state(last, table)
    if st is None:
        # "Jeffersonville IN" / "Edmonton Alberta" written without a comma.
        for n in (2, 1):
            words = last.split()
            if len(words) > n and _state(" ".join(words[-n:]), table):
                st = _state(" ".join(words[-n:]), table)
                parts = parts[:-1] + [" ".join(words[:-n])]
                break
        else:
            parts = parts[:-1]
            st = re.sub(r"\s*Area$", "", last)  # e.g. "New England Area"
            if not parts:
                return st
            return f"{parts[-1]}, {st}" if parts[-1].lower() != "unknown" else st
    else:
        parts = parts[:-1]
    city = parts[-1] if parts else ""
    if not city or city.lower() == "unknown":
        # Only the state: write it out ("Arizona"), not "AZ".
        for name, ab in table.items():
            if ab == st and len(name) > 2:
                return name.title()
        return st
    return f"{city} {st}"


def _heading_place(book_json=None, heading=None):
    if heading is None:
        try:
            heading = json.loads(book_json).get("heading", [])
        except Exception:
            return ""
    info = [h.get("t", "") for h in heading if isinstance(h, dict) and h.get("k") == "info"]
    # The first info line is the code (e.g. 47-0412); the next one is the place.
    for t in info[1:]:
        t = t.strip()
        if t and not re.match(r"^\d{2}-\d{4}", t):
            return t
    return ""


def make_places(english, tamil, en_hub_heads=None):
    en = {c.upper(): short_place(_heading_place(b["json"])) for c, b in english.items()}
    # VGR's heading has no place for some messages; MessageHub's English copy often does.
    for c, heading in (en_hub_heads or {}).items():
        if not en.get(c):
            en[c] = short_place(_heading_place(heading=heading))
    ta_raw = {c.upper(): _heading_place(b["json"]) for c, b in tamil.items()}
    # Tamil-script place names -> English, learned from messages that have both.
    learn = {}
    for c, raw in ta_raw.items():
        if raw and not re.search(r"[A-Za-z]", raw) and en.get(c):
            learn.setdefault(re.sub(r"\s+", "", raw), en[c])
    places = {}
    for c in set(en) | set(ta_raw):
        p = en.get(c) or ""
        raw = ta_raw.get(c, "")
        if not p and raw:
            p = short_place(raw) if re.search(r"[A-Za-z]", raw) else learn.get(re.sub(r"\s+", "", raw), "")
        if p:
            places[c] = p
    return places


def sync_places(db, english, tamil, en_hub_heads, dry_run):
    places = make_places(english, tamil, en_hub_heads)
    text = json.dumps(places, ensure_ascii=False, sort_keys=True)
    version = hashlib.sha1(text.encode("utf-8")).hexdigest()[:12]
    snap = db.document("catalog/places").get()
    if snap.exists and (snap.to_dict() or {}).get("version") == version:
        print("Places: no change.")
        return
    print(f"Places: {len(places)} messages {'(dry run)' if dry_run else 'uploaded'}.")
    if not dry_run:
        db.document("catalog/places").set({"version": version, "json": text})
