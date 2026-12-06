r"""LivingWord - English sermon audio -> words with their times (for read-along later).

Reads   Documents\VGR\Audio_English\*.m4a
Writes  Documents\VGR\Whisper_English\<code>.json   (one small file per message)
Model   with an NVIDIA graphics card: Whisper large-v3-turbo on the card (more accurate, much faster;
        downloaded once, ~1.6 GB). Without one: OneDrive\Desktop\APP_Books\whisper-base.en on the processor.

Messages already done are skipped, so it can be stopped (close the window) and started again.
Give years (e.g. 61-65) to do only those, so two laptops can share the work.
"""
import os, sys, json, time, ctypes

HOME = os.path.expanduser('~')
AUD = os.path.join(HOME, 'Documents', 'VGR', 'Audio_English')
OUT = os.path.join(HOME, 'Documents', 'VGR', 'Whisper_English')
MODEL = os.path.join(HOME, 'OneDrive', 'Desktop', 'APP_Books', 'whisper-base.en')
os.makedirs(OUT, exist_ok=True)

# Keep Windows awake while this runs (the screen may still turn off).
try:
    ctypes.windll.kernel32.SetThreadExecutionState(0x80000000 | 0x00000001)
except Exception:
    pass

import numpy as np
import av
from faster_whisper import WhisperModel


def transcribe_long(model, audio, piece=600.0):
    """Whisper on 10-minute pieces (keeps memory low); word times are for the whole file."""
    sr, dur, pos, words = 16000, len(audio) / 16000, 0.0, []
    while pos < dur - 1.5:  # (a last scrap under 1.5 s is only silence or applause)
        end = min(dur, pos + piece + 5)
        part = audio[int(pos * sr):int(end * sr)]
        try:
            segs, _ = model.transcribe(part, language='en', beam_size=1,
                                       word_timestamps=True, condition_on_previous_text=False, vad_filter=True,
                                       vad_parameters=dict(threshold=0.35, min_silence_duration_ms=700))
            segs = list(segs)
        except (IndexError, ValueError):  # (a rare speech-detector bug on odd audio)
            segs = []
        got = [[round(pos + w.start, 2), round(pos + w.end, 2), w.word.strip()]
               for s in segs for w in (s.words or [])]
        # Noisy old recordings: the speech detector can miss the preaching altogether.
        # Under ~60 words a minute: listen again to the whole piece without it.
        if len(got) < 60 * (end - pos) / 60:
            segs, _ = model.transcribe(part, language='en', beam_size=1, word_timestamps=True,
                                       condition_on_previous_text=False, vad_filter=False,
                                       no_speech_threshold=None, log_prob_threshold=None,
                                       compression_ratio_threshold=None)
            again = [[round(pos + w.start, 2), round(pos + w.end, 2), w.word.strip()]
                     for s in segs for w in (s.words or [])]
            if len(again) > len(got):
                got = again
        if end >= dur:
            words += got; break
        keep = [w for w in got if w[0] < pos + piece]
        words += keep
        pos = keep[-1][1] if keep else pos + piece
    return words


def load(path):
    """Audio file -> 16 kHz mono float32 (works with every PyAV version)."""
    out = []
    with av.open(path) as c:
        rs = av.AudioResampler(format='s16', layout='mono', rate=16000)
        for frame in c.decode(audio=0):
            for f in rs.resample(frame):
                out.append(f.to_ndarray().reshape(-1))
        for f in rs.resample(None) or []:
            out.append(f.to_ndarray().reshape(-1))
    return np.concatenate(out).astype(np.float32) / 32768


def code_of(name):
    return name.split(' ')[0].split('.')[0]


def gpu_model():
    """Whisper on an NVIDIA card, or None when there is none (or its libraries are missing)."""
    try:
        import ctranslate2
        if ctranslate2.get_cuda_device_count() < 1:
            return None
        # The CUDA libraries pip installed (nvidia-cublas-cu12, nvidia-cudnn-cu12) must be findable.
        import site, glob
        for sp in site.getsitepackages() + [site.getusersitepackages()]:
            for d in glob.glob(os.path.join(sp, 'nvidia', '*', 'bin')):
                os.add_dll_directory(d)
                os.environ['PATH'] = d + os.pathsep + os.environ['PATH']
        m = WhisperModel('large-v3-turbo', device='cuda', compute_type='float16')
        m.transcribe(np.zeros(16000, np.float32), language='en')   # fails here if CUDA is not usable
        return m
    except Exception as e:
        print(f'  (graphics card not usable: {e})')
        return None


print('Loading the model ...')
model = gpu_model()
MODEL_NAME = 'large-v3-turbo'
if model is not None:
    print('Using the NVIDIA graphics card (large-v3-turbo).')
else:
    # A third of the processor threads: slower, but the laptop stays cool. (--threads N to change.)
    threads = max(2, (os.cpu_count() or 4) // 3)
    for i, x in enumerate(sys.argv):
        if x == '--threads' and i + 1 < len(sys.argv): threads = int(sys.argv[i + 1])
    print(f'Using the processor ({threads} threads, base.en).')
    model = WhisperModel(MODEL, device='cpu', compute_type='int8', cpu_threads=threads)
    MODEL_NAME = 'base.en'

# Optional years to do, e.g. "47-60" (so two laptops can share the work without overlap).
years = None
for a in sys.argv[1:]:
    if '-' in a and a.replace('-', '').isdigit():
        y1, y2 = (int(x) for x in a.split('-'))
        years = range(y1, y2 + 1)
files = sorted(f for f in os.listdir(AUD) if f.lower().endswith('.m4a')
               and (years is None or int(f[:2]) in years))
if years:
    print(f'Doing the messages of {years.start}- to {years.stop - 1}- only.')
total = len(files)
start = time.time()
done_now = 0
for f in files:
    code = code_of(f)
    dst = os.path.join(OUT, code + '.json')
    if os.path.exists(dst):
        continue
    t0 = time.time()
    try:
        audio = load(os.path.join(AUD, f))
    except Exception as e:
        print(f'  {code}: could not read the audio ({e}) - skipped')
        continue
    dur = len(audio) / 16000
    words = transcribe_long(model, audio)
    tmp = dst + '.part'
    with open(tmp, 'w', encoding='utf-8') as fh:
        json.dump({'code': code, 'duration': round(dur, 1), 'model': MODEL_NAME, 'words': words}, fh)
    os.replace(tmp, dst)
    took = time.time() - t0
    done_now += 1
    have = sum(1 for x in files if os.path.exists(os.path.join(OUT, code_of(x) + '.json')))
    line = (f"{time.strftime('%Y-%m-%d %H:%M')}  {code}  {dur/60:.0f} min audio  {len(words)} words  "
            f"{took/60:.1f} min ({dur/took:.1f}x)   [{have} of {total} done]")
    print(line, flush=True)
    with open(os.path.join(OUT, '_progress.txt'), 'a', encoding='utf-8') as fh:
        fh.write(line + '\n')

print(f'\nFinished. {done_now} new this time. Results in {OUT}')
