"""English + Tamil recordings (one file, Brother Branham's English and the interpreter's
Tamil in turns): where the Tamil parts are, so the app can play the Tamil only.

The English parts are VGR's own English recording, put in between the Tamil. So the
English recording (Audio_English) is looked for inside the joint one, 2 seconds at a time,
in order; what is found is English, the rest is Tamil. No internet, no GPU.

    python tools\\merged_turns.py            (all not done yet; ~20 s a recording)
    python tools\\merged_turns.py --limit 10

Writes Documents\\VGR\\Switch_Merged\\<code>.json: {"en": [[start, end], ...],
"ta": [[start, end], ...], "cover": how much of the English was found (0..1)}.
publish_books.bat sends the Tamil parts to the app (only when cover >= 0.6).
"""
import json
import os
import re
import sys
import time
from pathlib import Path

import av
import numpy as np

VGR = Path(os.environ.get("LW_VGR") or Path.home() / "Documents" / "VGR")
MERGED = VGR / "Audio_EN_TA_Merged"
ENGLISH = VGR / "Audio_English"
OUT = VGR / "Switch_Merged"

SR, HOP, N = 8000, 400, 1024   # 20 frames a second
BLOCK = 40                     # 2 s of English looked for at a time
AHEAD = 20 * 150               # looked for within the next 150 s of the joint recording
GOOD = 0.5                     # correlation that counts as found


def load(path):
    c = av.open(path)
    r = av.AudioResampler(format="s16", layout="mono", rate=SR)
    out = []
    for f in c.decode(c.streams.audio[0]):
        for g in r.resample(f):
            out.append(g.to_ndarray().ravel())
    for g in r.resample(None):
        out.append(g.to_ndarray().ravel())
    return np.concatenate(out).astype(np.float32) / 32768


def feats(x):
    nfr = (len(x) - N) // HOP
    w = np.hanning(N).astype(np.float32)
    bands = np.array_split(np.arange(8, 400), 24)
    out = []
    for s0 in range(0, nfr, 4000):
        fr = np.arange(s0, min(nfr, s0 + 4000))
        F = np.abs(np.fft.rfft(x[np.arange(N)[None, :] + HOP * fr[:, None]] * w, axis=1))
        out.append(np.stack([F[:, b].sum(1) for b in bands], 1))
    L = np.log(np.concatenate(out) + 1e-3)
    L -= L.mean(1, keepdims=True)
    L = (L - L.mean(0)) / (L.std(0) + 1e-6)
    e = np.log(np.concatenate(out).sum(1) + 1e-3)   # loudness (to skip silence)
    return L.astype(np.float32), e


def find(E, M, eloud):
    """Positions in M of each 2 s English block, in order."""
    found = []
    pos = 0
    quiet = np.percentile(eloud, 25)
    sq = (M ** 2).sum(1)
    csq = np.concatenate([[0], np.cumsum(sq)])
    for s in range(0, E.shape[0] - BLOCK, BLOCK):
        if eloud[s:s + BLOCK].mean() < quiet:
            continue  # (a pause: nothing to find)
        q = E[s:s + BLOCK]
        lo, hi = pos, min(M.shape[0] - BLOCK, pos + AHEAD)
        if hi <= lo:
            break
        seg = M[lo:hi + BLOCK]
        # correlation at each position (all bands)
        from numpy.lib.stride_tricks import sliding_window_view
        win = sliding_window_view(seg, (BLOCK, seg.shape[1]))[:, 0]
        cor = np.einsum("pij,ij->p", win, q)
        en = np.sqrt(csq[lo + BLOCK:hi + BLOCK + 1] - csq[lo:hi + 1]) * np.sqrt((q ** 2).sum())
        r = cor[: len(en)] / (en + 1e-6)
        k = int(r.argmax())
        if r[k] >= GOOD:
            found.append((s, lo + k, float(r[k])))
            pos = lo + k + BLOCK
    return found


def spans(found, total, E, M):
    """English parts of the joint recording: the blocks found, joined where nothing was
    put in between; where the Tamil was put in, the English not found around it is split
    at the place where the sound matches best (frame by frame)."""
    def sim(e0, m0, n):
        # each frame's likeness (cosine of the bands)
        if n <= 0:
            return np.zeros(0)
        a, b = E[e0:e0 + n], M[m0:m0 + n]
        return (a * b).sum(1) / (np.linalg.norm(a, axis=1) * np.linalg.norm(b, axis=1) + 1e-6)

    en = []
    prev = None
    for s, m, _r in found:
        if prev is None:
            en.append([m, m + BLOCK])
            prev = (s, m)
            continue
        ps, pm = prev
        ds, dm = s - ps, m - pm
        if abs(dm - ds) <= 20:
            en[-1][1] = m + BLOCK  # nothing put in between
        else:
            miss = ds - BLOCK  # English frames not found between the two blocks
            if miss > 0 and dm - ds > 0:
                after = sim(ps + BLOCK, pm + BLOCK, miss)     # if it went on right after
                before = sim(ps + BLOCK, m - miss, miss)      # if it came just before
                # split k: first k frames after the block before, the rest before this one
                score = np.concatenate([[0], np.cumsum(after)]) + np.concatenate([np.cumsum(before[::-1])[::-1], [0]])
                k = int(score.argmax())
                en[-1][1] = pm + BLOCK + k
                start = m - (miss - k)
            else:
                start = m
            en.append([start, m + BLOCK])
        prev = (s, m)
    # seconds; Tamil = what is left (1.5 s or more)
    en = [[a / 20, b / 20] for a, b in en]
    joined = []
    for a, b in en:
        if joined and a - joined[-1][1] < 1.5:
            joined[-1][1] = max(joined[-1][1], b)
        else:
            joined.append([a, b])
    ta, last = [], 0.0
    for a, b in joined:
        if a - last >= 1.5:
            ta.append([round(last, 2), round(a, 2)])
        last = b
    if total - last >= 1.5:
        ta.append([round(last, 2), round(total, 2)])
    return [[round(a, 2), round(b, 2)] for a, b in joined], ta




def turns(english_file, joint_file):
    en_x, mx_x = load(str(english_file)), load(str(joint_file))
    E, eloud = feats(en_x)
    M, _ = feats(mx_x)
    found = find(E, M, eloud)
    en, ta = spans(found, len(mx_x) / SR, E, M)
    quiet = np.percentile(eloud, 25)
    loud = sum(1 for s in range(0, E.shape[0] - BLOCK, BLOCK) if eloud[s:s + BLOCK].mean() >= quiet)
    return {"en": en, "ta": ta, "cover": round(len(found) / max(1, loud), 3)}


def main():
    limit = int(sys.argv[sys.argv.index("--limit") + 1]) if "--limit" in sys.argv else 10 ** 6
    only = [a.upper() for a in sys.argv[1:] if re.fullmatch(r"\d\d-\d{4}[A-Za-z]?", a)]
    index = json.load(open(MERGED / "_index.json", encoding="utf-8"))
    files = {p.name: p for p in MERGED.rglob("*") if p.is_file() and "_orig" not in p.parts}
    english_files = {}
    for name in sorted(os.listdir(ENGLISH)):
        english_files.setdefault(re.split(r"[ .]", name)[0].upper(), []).append(ENGLISH / name)
    OUT.mkdir(exist_ok=True)
    done = 0
    for code, f in sorted(index.items()):
        code = code.upper()
        if only and code not in only:
            continue
        out = OUT / f"{code}.json"
        if out.exists() and not only:
            continue
        joint = files.get(f["file"])
        english = english_files.get(code, [])
        if not joint or not english:
            continue
        if done >= limit:
            break
        t0 = time.time()
        try:
            r = turns(english[0], joint)
        except Exception as e:
            print(f"{code}: could not read ({e})")
            continue
        json.dump(r, open(out, "w"))
        done += 1
        print(f"{code}: Tamil parts {len(r['ta'])}, English found {r['cover']:.0%} ({time.time() - t0:.0f} s)", flush=True)
    left = sum(1 for c in index if not (OUT / f"{c.upper()}.json").exists())
    print(f"Done {done}; not done yet: {left}")


if __name__ == "__main__":
    main()
