"""Shared helpers for the auto-edit pipeline (analyze.py -> edl.json -> render.py)."""
import json, math, os, struct, subprocess, wave

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def _kit():
    """The folder with ffmpeg, ffprobe and whisper-cli that comes inside a downloaded Cutroom.app, or None.
    The app names it when it runs a script, and leaves a note in 07_scripts/.tools for runs from Terminal."""
    note = os.path.join(ROOT, "07_scripts", ".tools")
    for d in (os.environ.get("CUTROOM_TOOLS"), open(note).read().strip() if os.path.exists(note) else None):
        if d and os.path.exists(os.path.join(d, "ffmpeg")): return d


KIT = _kit()
if KIT:
    FF, FP, WHISPER = (os.path.join(KIT, x) for x in ("ffmpeg", "ffprobe", "whisper-cli"))
else:  # Homebrew lives in /opt/homebrew on Apple silicon and in /usr/local on Intel
    BREW = next((b for b in ("/opt/homebrew", "/usr/local") if os.path.exists(b + "/opt/ffmpeg-full/bin/ffmpeg")), "/opt/homebrew")
    FF, FP, WHISPER = BREW + "/opt/ffmpeg-full/bin/ffmpeg", BREW + "/opt/ffmpeg-full/bin/ffprobe", "whisper-cli"
MODEL = os.path.join(ROOT, "06_assets/models/ggml-small.en.bin")
GRADE_SH = os.path.join(ROOT, "07_scripts/grade.sh")
LUT = os.path.join(ROOT, "06_assets/luts/room_warm.cube")
W, H, FPS = 1080, 1920, 30
VIDEO_EXT = (".mov", ".mp4", ".m4v")


def run(cmd, **kw):
    return subprocess.run(cmd, check=True, **kw)


def probe(path):
    out = subprocess.check_output([FP, "-v", "error", "-select_streams", "v:0", "-show_entries",
                                   "stream=width,height,color_transfer:stream_side_data=rotation:format=duration",
                                   "-of", "json", path], text=True)
    d = json.loads(out)
    s = d["streams"][0]
    rot = 0
    for sd in s.get("side_data_list", []):
        if "rotation" in sd:
            rot = int(sd["rotation"])
    w, h = s["width"], s["height"]
    if abs(rot) == 90:
        w, h = h, w
    has_audio = bool(json.loads(subprocess.check_output(
        [FP, "-v", "error", "-select_streams", "a", "-show_entries", "stream=index", "-of", "json", path],
        text=True)).get("streams"))
    return {"w": w, "h": h, "dur": float(d["format"]["duration"]),
            "hdr": s.get("color_transfer") in ("arib-std-b67", "smpte2084"), "audio": has_audio}


# ---------- color ----------
def _tonemap_prefix():
    g = subprocess.check_output([GRADE_SH, "1", "1", "1"], text=True).strip()
    return g.split(",colorchannelmixer")[0]


# Plain HDR->SDR conversion only: no LUT, no white-balance shift, no fade. The user found the warm
# "series look" washed them out (2026-12-04), so footage stays as the phone shot it.
TONEMAP = ("zscale=tin=arib-std-b67:min=bt2020nc:pin=bt2020:rin=tv:t=linear:npl=100,format=gbrpf32le,"
           "zscale=p=bt709,tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv")


def grade_filter(hdr, rg=1.0, bg=1.0, ex=1.0):
    """iPhone HLG -> normal video with natural contrast; SDR passes through. (rg/bg/ex kept for old callers, unused.)"""
    return (TONEMAP + "," if hdr else "") + "format=yuv420p"


def auto_wb(path, info):
    """Gray-world white balance + exposure, damped so it nudges rather than neutralises the room's warmth."""
    pre = _tonemap_prefix() + "," if info["hdr"] else ""
    t = min(info["dur"] / 2, 2.0)
    raw = subprocess.check_output([FF, "-v", "error", "-ss", f"{t}", "-i", path, "-frames:v", "1",
                                   "-vf", f"{pre}scale=96:-2,format=rgb24", "-f", "rawvideo", "-"])
    n = len(raw) // 3
    r = sum(raw[0::3]) / n / 255; g = sum(raw[1::3]) / n / 255; b = sum(raw[2::3]) / n / 255
    clamp = lambda v, lo, hi: max(lo, min(hi, v))
    rg = clamp(1 + 0.5 * (g / max(r, 1e-3) - 1), 0.92, 1.08)
    bg = clamp(1 + 0.5 * (g / max(b, 1e-3) - 1), 0.92, 1.08)
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    # only fix exposure when a clip is clearly too dark/bright (white-walled rooms read bright but are fine)
    tgt = 0.32 if y < 0.32 else 0.62 if y > 0.62 else y
    ex = clamp(1 + 0.5 * (tgt / max(y, 1e-3) - 1), 0.9, 1.12)
    return round(rg, 3), round(bg, 3), round(ex, 3)


# ---------- audio ----------
def extract_wav(path, out):
    run([FF, "-v", "error", "-y", "-i", path, "-ac", "1", "-ar", "16000", out])


def envelope(wav_path, win_s=0.01):
    w = wave.open(wav_path); sr = w.getframerate(); n = w.getnframes()
    data = struct.unpack(f"<{n}h", w.readframes(n)); win = int(sr * win_s)
    env = []
    for i in range(0, n - win, win):
        seg = data[i:i + win]
        env.append(math.sqrt(sum(x * x for x in seg) / win))
    return env, win_s


def voiced_regions(env, step, min_gap=0.32, min_len=0.12):
    """Speech regions from the volume envelope: threshold between noise floor and speech level."""
    if not env:
        return []
    s = sorted(env)
    floor = s[int(len(s) * 0.10)]; loud = s[int(len(s) * 0.95)]
    thr = floor + (loud - floor) * 0.10
    on = [v > thr for v in env]
    regs, start = [], None
    for i, v in enumerate(on + [False]):
        if v and start is None:
            start = i
        elif not v and start is not None:
            regs.append([start * step, i * step]); start = None
    merged = []
    for r in regs:
        if merged and r[0] - merged[-1][1] < min_gap:
            merged[-1][1] = r[1]
        else:
            merged.append(r)
    return [r for r in merged if r[1] - r[0] >= min_len]


# ---------- look-aways (speaker turns to notes / off camera) ----------
GAZE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "gaze")


def away_spans(path, hdr=False, fps=4):
    """[[start, end], ...] seconds where the speaker has turned away from the camera (head turned >25°
    from their usual direction, e.g. reading notes). These moments must never be visible in an edit."""
    import json as _j, statistics, tempfile, glob
    with tempfile.TemporaryDirectory() as td:
        pre = TONEMAP + "," if hdr else ""
        run([FF, "-v", "error", "-i", path, "-vf", f"{pre}fps={fps},scale=480:-2", os.path.join(td, "f%05d.jpg")])
        fr = sorted(glob.glob(os.path.join(td, "f*.jpg")))
        rows = [_j.loads(l) for l in subprocess.check_output([GAZE, *fr], text=True).splitlines()] if fr else []
    faces = [r for r in rows if r["face"]]
    if not faces:
        return []
    my, mp = statistics.median(r["yaw"] for r in faces), statistics.median(r["pitch"] for r in faces)
    # T = head turned away (notes on a laptop to the side); F = facing camera, or looking down at the
    # object in their hands (pitch only) — that's a demo, fine to show; N = no face found
    st = ["N" if not r["face"] else "T" if abs(r["yaw"] - my) > 25 else "F" for r in rows]
    # no face next to a head turn = still turned away; no face between frontal frames = the object is
    # held up in front of the face (showing it) — keep that
    for _ in range(len(st)):
        changed = False
        for i, c in enumerate(st):
            if c == "N" and ((i > 0 and st[i - 1] == "T") or (i + 1 < len(st) and st[i + 1] == "T")):
                st[i] = "T"; changed = True
        if not changed: break
    bad = [c == "T" for c in st]
    spans, start = [], None
    for i, b in enumerate(bad + [False]):
        t = i / fps
        if b and start is None: start = t
        if not b and start is not None:
            spans.append([round(max(0, start - 0.25), 2), round(t + 0.1, 2)]); start = None
    merged = []
    for a, b in spans:  # close gaps under 0.6 s: a quick glance back isn't really "back"
        if merged and a - merged[-1][1] < 0.6: merged[-1][1] = b
        else: merged.append([a, b])
    return merged
