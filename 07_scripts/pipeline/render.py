#!/usr/bin/env python3
"""Step 3: render a video from an edit list.

Usage: python3 07_scripts/pipeline/render.py 02_work/<episode>/<name>.json [--sdr] [--no-qa] [--progress]
  --progress: one "PROGRESS <k>/<n> <stage>" line at the start of each stage (for the Cutroom app)
While rendering, render_<name>/.busy holds the pid; a second render of the same edit list exits 3.
HDR by default whenever the talking footage is HDR (iPhone/DJI HLG): output stays 10-bit HLG HEVC, photos and
text brought to HDR reference white. SDR footage gives a normal SDR H.264 file. --sdr forces SDR.
Output: 04_review/<episode>_<name>.mp4 (1080x1920, 30fps, captions burned in, -14 LUFS)

Edit list format:
{
  "title": "D&D dice",                # optional object name shown over the hook ("" or absent to hide)
  "accent": "#71282E",                # optional; default = picked from the object in the first cutaway
  "fix": {"Tax East": "PAX East"},    # transcription fixes applied to captions
  "speech": [                         # spoken pieces in story order -> continuous talking track
    {"phrase": "P1-12"}  or  {"src": "IMG_9777", "in": 30.95, "out": 33.30}
    # optional "caption": "..." overrides whisper; "denoise": false keeps a piece's audio untouched (instrument takes); "silent": true = picture only (e.g. a held close-up at the end);
    # "demo": true = this piece shows the object held over the face (checked by eye), not a look-away;
    #   its words sit on the top line, above the object
  ],
  "overlays": [                       # cutaways laid OVER the talking track (audio keeps playing).
    # covers pieces from..to (inclusive); optional start/end = seconds into the 'from' piece / into the 'to' piece
    {"from": 0, "to": 0, "broll": "IMG_9780", "offset": 0.0},
    {"from": 1, "to": 3, "start": 1.2, "image": "img/pax.jpg", "style": "card"}   # style: card | full
  ],
  # {"want": "picture"|"broll", "note": "Micro Center store"} with no image/broll = asked for in Cutroom, not filled yet:
  # skipped here. "mine": true = placed by hand in Cutroom; ignored here, tells Claude to leave it where it is
  "captions": [{"src": "IMG_9777", "in": 31.2, "out": 31.6, "text": "Vega", "covers": [[31.2, 31.55]]}],
                                      # the user's own caption changes from Cutroom (see captions.py); never edit these
  "denoise": true,                    # default: highpass + FFT denoiser on every talking piece (heater/fan noise); a number (e.g. 24) = stronger
  "cover": 12.4,                      # optional: caption-free instant (s) to use as the grid cover (thumbnailOffset)
  "whoosh": 0.08,                     # soft whoosh, only when a photo card comes in (an overlay can add "whoosh": true); false = off
  # b-roll overlays may add "sound": 0.6 to play that clip's own audio (e.g. the dice landing) at that volume
  "music": {"file": "06_assets/music/x.mp3", "volume": 0.13}   # optional; absent = auto-pick a track from
                                      # 06_assets/music (same track for the same episode), false = no music.
                                      # Music is ducked under the voice and fades out before a silent end hold.
}
Put overlays across the cuts between pieces: the cut then happens under the cutaway and isn't seen.
"""
import atexit, hashlib, json, os, re, subprocess, sys
from common import *
from accent import accent, ass_colour
import captions, style

edl_path = os.path.abspath([a for a in sys.argv[1:] if not a.startswith("--")][0])
work = os.path.dirname(edl_path)
episode = os.path.basename(work)
name = os.path.splitext(os.path.basename(edl_path))[0]
edl = json.load(open(edl_path))
for o in edl.get("overlays", []):
    if not (o.get("broll") or o.get("image")):
        print(f"note: skipped a {o.get('want', 'cutaway')} that isn't filled in yet: {o.get('note') or 'no description'}")
edl["overlays"] = [o for o in edl.get("overlays", []) if o.get("broll") or o.get("image")]
A = json.load(open(os.path.join(work, "analysis.json")))
CL = A["clips"]; SRC = os.path.join(ROOT, A["src_dir"])
out_dir = os.path.join(work, "render_" + name); os.makedirs(out_dir, exist_ok=True)
# one render per edit list at a time: .busy holds the pid of the render in progress
BUSY = os.path.join(out_dir, ".busy")
try:
    _pid = int(open(BUSY).read().strip())
    os.kill(_pid, 0)
    print(f"BUSY: {name} is already rendering (pid {_pid})"); sys.exit(3)
except (FileNotFoundError, ValueError, ProcessLookupError):
    pass  # no lock, or a stale one (dead pid): take it
except PermissionError:  # pid alive but owned by someone else
    print(f"BUSY: {name} is already rendering (pid {_pid})"); sys.exit(3)
open(BUSY, "w").write(str(os.getpid()))


def unlock():
    try:
        if open(BUSY).read().strip() == str(os.getpid()): os.remove(BUSY)
    except OSError:
        pass
atexit.register(unlock)
PROGRESS = "--progress" in sys.argv
STYLE = style.load(); CAP, PIC = STYLE["captions"], STYLE["pictures"]
STAGES = 5 if "--no-qa" in sys.argv else 6


def stage(k, text):
    if PROGRESS: print(f"PROGRESS {k}/{STAGES} {text}", flush=True)
phr = {p["id"]: (n, p) for n, c in CL.items() for p in c["phrases"]}
# HDR if most of the talking footage is HDR (the user prefers HDR, 2026-12-04); --sdr overrides
_talk = [s_.get("src") or phr[s_["phrase"]][0] for s_ in edl["speech"]]
_srcs = [CL[n] for n in CL if n in _talk] or list(CL.values())
HDR = "--sdr" not in sys.argv and sum(c["hdr"] for c in _srcs) * 2 > len(_srcs)
print("output: HDR (HLG)" if HDR else "output: SDR")


def clip_path(n): return os.path.join(SRC, CL[n]["file"])
PF, PFA = ("yuv420p10le", "yuva420p10le") if HDR else ("yuv420p", "yuva420p")
# SDR picture -> HLG, with SDR white at HLG reference white (75% signal)
SDR2HLG = "zscale=tin={t}:pin=bt709:min={m}:rin={r}:t=arib-std-b67:p=bt2020:m=bt2020nc:r=tv:npl=203,format=yuv420p10le"


def graded(n):
    c = CL[n]
    if not HDR: return grade_filter(c["hdr"], *c["wb"])
    return "format=yuv420p10le" if c["hdr"] else SDR2HLG.format(t="bt709", m="bt709", r="tv")


def pic_in():  # a still photo (sRGB) entering the timeline
    return ("," + SDR2HLG.format(t="iec61966-2-1", m="gbr", r="full").replace("zscale=", "format=gbrp,zscale=", 1)) if HDR else ""


def hdr_hex(hexc):
    """the HLG code value that shows an SDR colour at the same brightness (text colours in HDR mode)"""
    if not HDR: return hexc
    raw = subprocess.check_output([FF, "-v", "error", "-f", "lavfi", "-i", f"color=0x{hexc[1:]}:s=2x2", "-frames:v", "1",
                                   "-vf", "format=gbrp," + SDR2HLG.format(t="iec61966-2-1", m="gbr", r="full").replace(
                                       ",format=yuv420p10le", ",format=gbrp"), "-f", "rawvideo", "-pix_fmt", "rgb24", "-"])
    return "#%02X%02X%02X" % tuple(raw[:3])


def cover():
    return f"scale={W}:{H}:force_original_aspect_ratio=increase:flags=lanczos,crop={W}:{H},setsar=1"


def push(z0, z1, d, ybias=0.45):
    """Slow continuous push-in from z0 to z1 over d seconds (no jump zooms)."""
    z = f"({z0}+({z1}-{z0})*t/{d:.3f})"
    return (f"scale=w='trunc({W}*{z}/2)*2':h='trunc({H}*{z}/2)*2':eval=frame:flags=lanczos,"
            f"crop={W}:{H}:(iw-{W})/2:(ih-{H})*{ybias},setsar=1")


# ---------- 1. talking track ----------
stage(1, "talking track")
pieces = captions.resolve(edl, CL)
SILENT = {i for i, s in enumerate(edl["speech"]) if s.get("silent")}
starts, files, t = [], [], 0.0
frame_toggle = 0
for i, (src, a, b) in enumerate(pieces):
    d = b - a; nf = max(1, round(d * FPS)); dr = nf / FPS
    contig_in = i > 0 and pieces[i-1][0] == src and abs(pieces[i-1][2] - a) < 1e-3
    # alternate framing at real cuts so they read as deliberate (continuous speech keeps its framing)
    if i > 0 and not contig_in:
        frame_toggle ^= 1
    z0, z1 = STYLE["zoom"][frame_toggle]
    out = os.path.join(out_dir, f"p{i:02d}.mov")
    run([FF, "-v", "error", "-y", "-ss", f"{a}", "-t", f"{d + 0.1}", "-i", clip_path(src), "-filter_complex",
         f"[0:v]{graded(src)},{cover()},fps={FPS},{push(z0, z1, dr)},trim=duration={dr}[v];"
         f"[0:a:0]{captions.voice_chain(edl, pieces, i, dr)}[a]",
         "-map", "[v]", "-map", "[a]", "-frames:v", str(nf), "-c:v", "libx264", "-preset", "fast", "-crf", "12",
         "-pix_fmt", PF, "-r", str(FPS), "-c:a", "pcm_s16le", out])
    starts.append(t); t += dr; files.append(out)
    print(f"piece {i:02d} {src} {a:.2f}-{b:.2f} ({dr:.2f}s)")
TOTAL = t; ends = starts[1:] + [TOTAL]
with open(os.path.join(out_dir, "concat.txt"), "w") as f:
    f.writelines(f"file '{p}'\n" for p in files)
base = os.path.join(out_dir, "base.mov")
run([FF, "-v", "error", "-y", "-f", "concat", "-safe", "0", "-i", os.path.join(out_dir, "concat.txt"), "-c", "copy", base])

def finish(w, h):
    """what the style does to a framed picture after its border"""
    if PIC["frame"] == "round":
        r = 48  # corner radius
        far = f"hypot(max(0,abs(X-{w}/2)-{w}/2+{r}),max(0,abs(Y-{h}/2)-{h}/2+{r}))"
        return f",format={PFA},geq=lum='p(X,Y)':cb='p(X,Y)':cr='p(X,Y)':a='if(lte({far},{r}),{1023 if HDR else 255},0)'"
    if PIC["frame"] == "tilt":
        return f",format={PFA},rotate=-3*PI/180:c=none:ow=rotw(3*PI/180):oh=roth(3*PI/180)"
    return ""


# ---------- 2. overlays (cutaways) ----------
stage(2, "overlays")
ov_inputs, ov_chain, spans, sfx = [], [], [], []
cur = "[0:v]"
AB = [[starts[o["from"]] + o.get("start", 0.0), (starts[o["to"]] + o["end"]) if "end" in o else ends[o["to"]]]
      for o in edl.get("overlays", [])]
for k in range(len(AB)):  # a gap under 0.6 s between cutaways (or before the end) is a flash, not a shot: close it
    nxt = min([x[0] for x in AB[k + 1:] if x[0] >= AB[k][1] - 1e-6] + [TOTAL])
    if 0 < nxt - AB[k][1] < 0.6:
        print(f"note: closed a {nxt - AB[k][1]:.2f}s gap after overlay {k}"); AB[k][1] = nxt
    if AB[k][0] < 0.6 and AB[k][0] > 0: AB[k][0] = 0.0
for k in range(len(AB) - 1):  # hand-off: keep this shot up until the next has fully faded in on top of it
    if abs(AB[k + 1][0] - AB[k][1]) < 0.1:
        AB[k][1] = min(TOTAL, AB[k + 1][0] + 0.3)
for k, o in enumerate(edl.get("overlays", [])):
    a, b = AB[k]
    d = b - a; nf = round(d * FPS); dr = nf / FPS
    f = os.path.join(out_dir, f"ov{k:02d}.mov")
    if "broll" in o:
        L = CL[o["broll"]]["dur"] - o.get("offset", 0.0)
        spd = max(0.5, min(1.0, L / d))  # slow the cutaway down rather than freeze it
        run([FF, "-v", "error", "-y", "-ss", f"{o.get('offset', 0.0)}", "-i", clip_path(o["broll"]), "-filter_complex",
             f"[0:v]{graded(o['broll'])},{cover()},setpts=(PTS-STARTPTS)/{spd},fps={FPS},"
             f"tpad=stop_mode=clone:stop_duration=3,{push(1.0, 1.06, dr, 0.5)},trim=duration={dr}[v]",
             "-map", "[v]", "-frames:v", str(nf), "-an", "-c:v", "libx264", "-preset", "fast", "-crf", "12",
             "-pix_fmt", PF, "-r", str(FPS), f])
        if o.get("sound"):  # the clip's own sound, kept in sync with its (possibly slowed) picture
            sw = os.path.join(out_dir, f"ov{k:02d}.wav")
            tempo = f"atempo={spd:.4f}," if spd < 0.999 else ""
            run([FF, "-v", "error", "-y", "-ss", f"{o.get('offset', 0.0)}", "-i", clip_path(o["broll"]), "-vn", "-af",
                 f"aresample=48000,aformat=channel_layouts=stereo,{tempo}atrim=duration={dr},"
                 f"afade=t=in:d=0.02,afade=t=out:st={max(0, dr - 0.2):.3f}:d=0.2,volume={o['sound']}", sw])
            sfx.append((sw, a))
    else:
        img = os.path.join(work, o["image"])
        if o.get("style", "card") == "full":
            vf = (f"[1:v]format=rgb24,scale={W*2}:{H*2}:force_original_aspect_ratio=increase,crop={W*2}:{H*2},"
                  f"zoompan=z='1+0.06*on/{nf}':x='iw/2-iw/zoom/2':y='ih/2-ih/zoom/2':d=1:s={W}x{H}:fps={FPS},"
                  f"setsar=1{pic_in()},format={PF}[v]")
        else:  # framed picture floating over the softly blurred, dimmed talking shot
            iw_, ih_ = map(int, subprocess.check_output(
                [FP, "-v", "error", "-show_entries", "stream=width,height", "-of", "csv=p=0", img], text=True)
                .strip().split(",")[:2])
            sc = min(860 / iw_, 1080 / ih_)
            B = PIC["border"] if PIC["frame"] in ("border", "tilt") else 0  # hard white border, square corners, no shadow
            if PIC["frame"] == "tilt": B *= 3; sc *= 0.92
            cw, ch = int(iw_ * sc) // 2 * 2 + 2 * B, int(ih_ * sc) // 2 * 2 + 2 * B
            white = hdr_hex("#FFFFFF").replace("#", "0x")
            vf = (f"[0:v]boxblur=28:2,eq=brightness=-0.10:saturation=0.85[bg];"
                  f"[1:v]format=rgb24,scale={(cw-2*B)*2}:{(ch-2*B)*2},zoompan=z='1+0.03*on/{nf}':"
                  f"x='iw/2-iw/zoom/2':y='ih/2-ih/zoom/2':d=1:s={cw-2*B}x{ch-2*B}:fps={FPS}{pic_in()},"
                  f"pad={cw}:{ch}:{B}:{B}:color={white}{finish(cw, ch)}[c];"
                  f"[bg][c]overlay=x=(W-w)/2:y=(H-h)*0.42,format={PF}[v]")
        run([FF, "-v", "error", "-y", "-ss", f"{a}", "-t", f"{dr + 0.1}", "-i", base,
             "-loop", "1", "-framerate", str(FPS), "-t", f"{dr + 0.1}", "-i", img,
             "-filter_complex", vf, "-map", "[v]", "-frames:v", str(nf), "-an", "-c:v", "libx264", "-preset", "fast",
             "-crf", "12", "-pix_fmt", PF, "-r", str(FPS), f])
    ov_inputs += ["-itsoffset", f"{a:.4f}", "-i", f]
    j = len(spans) + 1
    fd = min(0.25, dr / 4)
    ov_chain.append(f"[{j}:v]format={PFA},"
                    + (f"fade=t=in:st={a:.4f}:d={fd}:alpha=1," if a > 0.05 else "")  # opening shot: no fade, frame 1 is the object  # last shot holds to the end
                    # no fade-out when the video ends or another cutaway takes over here (it fades in on top);
                    # fading both would let the talking shot show through for a split second
                    + (f"fade=t=out:st={a + dr - fd:.4f}:d={fd}:alpha=1"
                       if a + dr < TOTAL - 0.05 and not any(abs(x[0] - (a + dr)) < 0.1 or x[0] < a + dr - 0.1 < x[1]
                                                            for x in AB[k + 1:]) else "null")
                    + f"[o{j}];"
                    f"{cur}[o{j}]overlay=eof_action=pass:enable='between(t,{a:.4f},{a + dr:.4f})'[c{j}]")
    cur = f"[c{j}]"; spans.append((a, a + dr))
    print(f"overlay {k} {o.get('broll') or o.get('image')} {a:.2f}-{a + dr:.2f}")

# a cut should land in a pause: warn when there's voice right at both sides of a join
def _lvl(src, t, d):
    r = subprocess.run([FF, "-hide_banner", "-ss", f"{max(0, t)}", "-t", f"{d}", "-i", clip_path(src), "-map", "0:a:0",
                        "-af", "astats", "-f", "null", "-"], capture_output=True, text=True).stderr
    v = [l for l in r.splitlines() if "RMS level dB" in l]
    try: return float(v[-1].split()[-1])
    except (IndexError, ValueError): return -99.0
for i in range(1, len(pieces)):
    (s0, a0, b0), (s1, a1, b1) = pieces[i - 1], pieces[i]
    if (s0 == s1 and abs(b0 - a1) < 1e-3) or i in SILENT or (i - 1) in SILENT: continue
    l0, l1 = _lvl(s0, b0 - 0.12, 0.12), _lvl(s1, a1, 0.12)
    if l0 > -32 and l1 > -32:
        print(f"WARNING cut mid-voice between pieces {i-1} and {i} ({b0:.2f} -> {a1:.2f}): {l0:.0f} / {l1:.0f} dB "
              f"— move both ends into pauses")

# a look-away (reading notes, off camera) must never be on screen: check every visible talking moment
for i, (src, a, b) in enumerate(pieces):
    if i in SILENT or edl["speech"][i].get("demo"): continue  # "demo": true = holding the object up, checked by eye
    for x, y in CL[src].get("away", []):
        lo, hi = max(a, x), min(b, y)
        if hi - lo <= 0: continue
        t0, t1 = starts[i] + lo - a, starts[i] + hi - a
        bare = t1 - t0 - sum(max(0, min(t1, q) - max(t0, p_)) for p_, q in spans)
        if bare > 0.15:
            print(f"WARNING look-away visible: piece {i} ({src} {lo:.1f}-{hi:.1f}) at {t0:.1f}-{t1:.1f}s "
                  f"— cut it or cover it with an overlay")

# timeline for qa.py (the automatic checks that run after the render)
json.dump({"total": TOTAL, "starts": starts, "ends": ends, "silent": sorted(SILENT),
           "pieces": [{"src": s_, "in": a_, "out": b_, "path": clip_path(s_),
                       "instrument": edl["speech"][i_].get("denoise", True) is False or edl["speech"][i_].get("caption") == ""}
                      for i_, (s_, a_, b_) in enumerate(pieces)],
           "overlays": [{"a": AB[k_][0], "b": AB[k_][1], "broll": o_.get("broll"), "image": o_.get("image"),
                         "offset": o_.get("offset", 0.0), "path": clip_path(o_["broll"]) if o_.get("broll") else None}
                        for k_, o_ in enumerate(edl.get("overlays", []))]},
          open(os.path.join(out_dir, "timeline.json"), "w"), indent=1)

comp = os.path.join(out_dir, "comp.mov")
chain = ";".join(ov_chain)
fc = (chain + ";" if chain else "") + f"{cur}format={PF}[v]"
run([FF, "-v", "error", "-y", "-i", base, *ov_inputs, "-filter_complex", fc, "-map", "[v]", "-map", "0:a",
     "-c:v", "libx264", "-preset", "fast", "-crf", "12", "-c:a", "copy", "-t", f"{TOTAL}", comp])

# ---------- 3. where is the subject? (so text never covers it) ----------
stage(3, "subject detection")
fr_dir = os.path.join(out_dir, "frames"); os.makedirs(fr_dir, exist_ok=True)
for x in os.listdir(fr_dir): os.remove(os.path.join(fr_dir, x))
run([FF, "-v", "error", "-y", "-i", comp, "-vf", "fps=4,scale=360:-2", os.path.join(fr_dir, "f%05d.jpg")])
frames = sorted(os.listdir(fr_dir))
det = subprocess.check_output([os.path.join(ROOT, "07_scripts/pipeline/subject"),
                               *[os.path.join(fr_dir, x) for x in frames]], text=True)
BOX = []  # (time, [x0,y0,x1,y1] in output pixels) ; frame n is at t=(n-0.5)/4
for line in det.splitlines():
    r = json.loads(line); n = int(re.search(r"f(\d+)", r["file"]).group(1))
    if r["box"]:
        x0, y0, x1, y1 = r["box"]; BOX.append(((n - 0.5) / 4, (x0 * W, y0 * H, x1 * W, y1 * H)))

# ---------- 4. captions: the words as heard (captions.json), with the user's changes from the edit list ----------
stage(4, "captions")
shown = captions.place(edl, pieces, starts, ends, captions.ensure(edl_path, edl, CL))

# caption line: fixed, above the head; moves only when the subject is there
BANDS = [430, 260, 600, 1330]  # 260 = above the head when someone sits high in frame; 1330 must stay last
LOW = 1400  # the line of a "low" style, inside the safe zone
SCALE = CAP["size"] / 156  # the numbers below were set at 156 px
BH = 190 * SCALE  # line height incl. edge


# what's behind each word? a word over a dark prop (black sign, shadow) flips to light so it stays readable
GW, GH = 135, 240  # tiny grey copy of the video, 4 frames a second
_g = subprocess.check_output([FF, "-v", "error", "-i", comp, "-vf", f"fps=4,scale={GW}:{GH},format=gray",
                              "-f", "rawvideo", "-pix_fmt", "gray", "-"])
GRAY = [_g[i:i + GW * GH] for i in range(0, len(_g), GW * GH)]


def dark_share(text, band, t0, t1, worst=True):
    """share of dark pixels behind the word: in its worst frame, or on average (worst=False)"""
    half = min(W // 2 - 60, int(len(text) * 36 * SCALE) + 20)  # rough word width
    x0, x1 = (W // 2 - half) * GW // W, (W // 2 + half) * GW // W
    y0, y1 = max(0, (band - 55) * GH // H), min(GH, (band + 55) * GH // H)
    shares = []
    for n in range(int(t0 * 4), min(len(GRAY), int(t1 * 4) + 1)):
        f = GRAY[n]; dark = tot = 0
        for y in range(y0, y1):
            row = f[y * GW + x0:y * GW + x1]
            dark += sum(1 for v in row if v < 80); tot += len(row)
        shares.append(dark / tot if tot else 0.0)
    if not shares: return 0.0
    return max(shares) if worst else sum(shares) / len(shares)


def overlap(band, t0, t1, bh=BH, text=""):
    # cutaways are framed with the object low and the top clear: keep the fixed line there
    # (saliency flags signs/lamps as "subjects", which would push words onto dark props)
    if any(a - 0.05 <= t0 and t1 <= b + 0.05 for a, b in spans):
        if band == BANDS[-1]: return 1.0  # low line would sit on the object
        ds = dark_share(text, band, t0, t1)  # step down off a dark prop (sign, lamp) only when needed
        return 0.0 if band == BANDS[0] and ds < 0.08 else ds + (0.0 if band == BANDS[0] else 0.05)
    tot = 0.0
    for tb, (x0, y0, x1, y1) in BOX:
        if t0 - 0.13 <= tb <= t1 + 0.13:
            tot += max(0, min(band + bh / 2, y1 + 24) - max(band - bh / 2, y0 - 24))
    return tot


def ts(x):
    x = max(0, x); return f"{int(x//3600)}:{int(x%3600//60):02d}:{x%60:05.2f}"


LIGHT_WORD = "{\\1c" + ass_colour(hdr_hex(CAP["light"]))[:2] + ass_colour(hdr_hex(CAP["light"]))[4:] + "&\\3c&H2A2A2A&\\3a&H90&}"  # warm white, faint dark edge
events, prev_band, CAP_AT = [], BANDS[0], []
for st, en, txt, _ in shown:
    if CAP["upper"]: txt = txt.upper()
    order = [prev_band] + [b for b in BANDS if b != prev_band]
    scores = [(overlap(b, st, en, text=txt), i, b) for i, b in enumerate(order)]
    band = min(scores)[2] if min(scores)[0] > 0 else next(b for s_, _, b in scores if s_ == 0)
    # while the object is held up to the lens ("demo" pieces, no cutaway) keep words up high, above it
    pi = max([q for q in range(len(starts)) if starts[q] <= st] or [0])
    if edl["speech"][pi].get("demo") and not any(a_ - 0.05 <= st and en <= b_ + 0.05 for a_, b_ in spans):
        band = BANDS[1]
    if CAP["place"] == "low": band = LOW
    prev_band = band
    CAP_AT.append((st, en, band))
    ds = dark_share(txt, band, st, en, worst=False)  # flip only if it's dark for most of the word
    flip = LIGHT_WORD if ds > 0.35 and not CAP["plate"] and CAP["color"] == "object" else ""  # mostly dark behind it (moving it did not help)
    if ds > 0.1: print(f"word '{txt}' at {st:.1f}s: {ds:.0%} dark behind" + (" -> light" if flip else ""))
    # "cover": a caption-free instant (the reel's grid cover = that frame, via thumbnailOffset)
    cv = edl.get("cover")
    if cv is not None and st < cv + 0.07 and en > cv - 0.07:
        if st < cv - 0.07:
            events.append(f"Dialogue: 1,{ts(st)},{ts(cv - 0.07)},Word,,0,0,0,,{{\\an5\\pos({W//2},{band})\\blur2}}{flip}" + txt)
        if en > cv + 0.07:
            events.append(f"Dialogue: 1,{ts(cv + 0.07)},{ts(en)},Word,,0,0,0,,{{\\an5\\pos({W//2},{band})\\blur2}}{flip}" + txt)
        continue
    events.append(f"Dialogue: 1,{ts(st)},{ts(en)},Word,,0,0,0,,{{\\an5\\pos({W//2},{band})\\blur2}}{flip}" + txt)

# optional object name over the hook: above the caption line, never on the subject
title = edl.get("title", "")
if title:
    hook_end = min(ends[0], 2.5)
    bands = [b for s_, e_, b in CAP_AT if s_ < hook_end]
    cap = min(bands) if bands else BANDS[0]
    ty = cap - 162 if cap - 162 >= 220 else cap + 150
    events.append(f"Dialogue: 2,{ts(0)},{ts(hook_end)},Title,,0,0,0,,{{\\an5\\pos({W//2},{ty})\\blur1.5\\fad(0,250)}}{title}")

# episode colour: from the edit list, else picked from the object in the first cutaway (already graded)
if edl.get("accent"):
    ACC = edl["accent"]
elif CAP["color"] != "object":
    ACC = CAP["color"]
else:
    tpick = (spans[0][0] + spans[0][1]) / 2 if spans else 1.0
    ACC = accent(comp, tpick)
C, EDGE = ass_colour(hdr_hex(ACC)), ass_colour(hdr_hex(CAP["outline"]), "60")
print(f"accent {ACC}")
FONT = CAP["font"]  # PostScript name: a family name silently falls back to a sans
SX, SY = CAP["stretch"]
# a plate is libass's opaque box (BorderStyle 3): the outline colour fills it, the outline width is its padding
BOX_, PLATE = ("3,14,0", ass_colour(hdr_hex(CAP["plate"]))) if CAP["plate"] else ("1,2.5,0", EDGE)
ass = f"""[Script Info]
ScriptType: v4.00+
PlayResX: {W}
PlayResY: {H}
WrapStyle: 2
ScaledBorderAndShadow: yes

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Word,{FONT},{CAP["size"]},{C},{C},{PLATE},&HFF000000,0,0,0,0,{SX},{SY},0,0,{BOX_},5,60,60,0,1
Style: Title,{FONT},72,{C},{C},{EDGE},&HFF000000,0,0,0,0,{SX},{SY},1,0,1,1.5,0,5,60,60,0,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
""" + "\n".join(events) + "\n"
open(os.path.join(out_dir, "captions.ass"), "w").write(ass)
_tl = json.load(open(os.path.join(out_dir, "timeline.json")))  # qa.py leaves the user's own captions alone
_tl["hand_captions"] = [[a_, b_] for a_, b_, _, hand_ in shown if hand_]
json.dump(_tl, open(os.path.join(out_dir, "timeline.json"), "w"), indent=1)

# ---------- 5. final: captions + music + clip sounds + loudness (2-pass) ----------
stage(5, "final mix and loudness")
def pick_music():
    m = edl.get("music")
    if m is False: return None
    if isinstance(m, str): m = {"file": m}
    if m is None and not STYLE["music"]: return None
    if isinstance(m, dict) and m.get("file"): return m
    opts = m if isinstance(m, dict) else {}  # e.g. {"volume": 0.3} = auto-pick a track at that level
    d = os.path.join(ROOT, "06_assets", "music")
    tracks = sorted(x for x in os.listdir(d) if x.lower().endswith((".mp3", ".wav", ".m4a", ".aac", ".flac"))) \
        if os.path.isdir(d) else []
    if not tracks: return None
    return {**opts, "file": os.path.join("06_assets", "music",
                                         tracks[int(hashlib.md5(episode.encode()).hexdigest(), 16) % len(tracks)])}

mus = pick_music()
ins = ["-i", comp]
graph = ["[0:a]aformat=channel_layouts=stereo" + (",asplit=2[vo][sc]" if mus else "[vo]")]
mix = ["[vo]"]
if mus:
    k = len(pieces) - 1  # music fades out before the silent hold at the end, leaving only the object's sound
    while k in SILENT: k -= 1
    fend = ends[k]
    mf = os.path.join(ROOT, mus["file"])
    lu = subprocess.run([FF, "-hide_banner", "-t", "60", "-i", mf, "-af", "ebur128", "-f", "null", "-"],
                        capture_output=True, text=True).stderr
    lufs = float(re.findall(r"I:\s+(-?[\d.]+) LUFS", lu)[-1])
    mgain = 10 ** ((-14 - lufs) / 20) * mus.get("volume", STYLE["music"] or 0.13)  # every track sits at the same level under the voice
    ins += ["-stream_loop", "-1", "-i", mf]
    graph.append(f"[1:a]aresample=48000,aformat=channel_layouts=stereo,volume={mgain:.4f},"
                 f"atrim=duration={TOTAL},afade=t=in:d=0.6,afade=t=out:st={max(0, fend - 1.2):.3f}:d=1.2[m0];"
                 f"[m0][sc]sidechaincompress=threshold=0.02:ratio=4:attack=30:release=500[m]")
    mix.append("[m]")
    print(f"music {mus['file']} ({lufs:.1f} LUFS -> x{mgain:.3f})")
for j, (sw, at) in enumerate(sfx, start=2 if mus else 1):
    ins += ["-i", sw]
    ms = int(at * 1000)
    graph.append(f"[{j}:a]adelay={ms}|{ms}[s{j}]")
    mix.append(f"[s{j}]")
WHOOSH = os.path.join(ROOT, "06_assets", "sfx", "whoosh.wav")  # peak 0.32 s in, lands on the cut
wv = edl.get("whoosh", STYLE["whoosh"])
if wv and os.path.exists(WHOOSH):
    for (a0, _), o in zip(spans, edl.get("overlays", [])):
        # sparing: only when a photo card comes in (or an overlay asks with "whoosh": true)
        if a0 < 0.3 or not (o.get("whoosh") or ("image" in o and o.get("whoosh") is not False)): continue
        j = ins.count("-i")  # index of the input added next
        ins += ["-i", WHOOSH]
        ms = int((a0 - 0.32) * 1000)
        graph.append(f"[{j}:a]volume={wv},adelay={ms}|{ms}[w{j}]")
        mix.append(f"[w{j}]")
amix = ";".join(graph) + ";" + "".join(mix) + (f"amix=inputs={len(mix)}:duration=first:normalize=0" if len(mix) > 1 else "anull")
meas = subprocess.run([FF, "-hide_banner", "-y", *ins, "-filter_complex",
                       f"{amix},loudnorm=I=-14:TP=-1.5:LRA=11:print_format=json[a]", "-map", "[a]", "-f", "null", "-"],
                      capture_output=True, text=True, check=True).stderr
m = json.loads(meas[meas.rindex("{"):meas.rindex("}") + 1])
ln = (f"loudnorm=I=-14:TP=-1.5:LRA=11:measured_I={m['input_i']}:measured_TP={m['input_tp']}:"
      f"measured_LRA={m['input_lra']}:measured_thresh={m['input_thresh']}:offset={m['target_offset']}:linear=true")
os.makedirs(os.path.join(ROOT, "04_review"), exist_ok=True)
_fd = os.path.join(ROOT, "06_assets", "fonts")  # fonts that come with the project
FONTS = f":fontsdir='{_fd}'" if os.path.isdir(_fd) and any(x.lower().endswith((".ttf", ".otf")) for x in os.listdir(_fd)) else ""
final = os.path.join(ROOT, "04_review", f"{episode}_{name}.mp4")
VCODEC = (["-c:v", "libx265", "-preset", "slow", "-crf", "18", "-pix_fmt", PF, "-tag:v", "hvc1",
           "-x265-params", "colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc:range=limited",
           "-color_primaries", "bt2020", "-color_trc", "arib-std-b67", "-colorspace", "bt2020nc", "-color_range", "tv"]
          if HDR else ["-c:v", "libx264", "-profile:v", "high", "-preset", "slow", "-crf", "18", "-pix_fmt", PF])
run([FF, "-v", "error", "-y", *ins, "-filter_complex", f"[0:v]ass=captions.ass{FONTS}[v];{amix},{ln},aresample=48000[a]",
     "-map", "[v]", "-map", "[a]", *VCODEC, "-r", str(FPS), "-c:a", "aac", "-b:a", "192k", "-ar", "48000",
     "-movflags", "+faststart", final], cwd=out_dir)
print(f"done {TOTAL:.1f}s -> {os.path.relpath(final, ROOT)}")
if "--no-qa" not in sys.argv:  # the checks for every mistake the user has caught before (see qa.py)
    stage(6, "QA")
    subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "qa.py"), edl_path])
unlock()
