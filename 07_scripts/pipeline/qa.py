#!/usr/bin/env python3
"""Step 4: automatic checks on a rendered video, one for every kind of mistake the user has caught.

Usage: python3 07_scripts/pipeline/qa.py 02_work/<episode>/<name>.json   (render.py runs it at the end)
Prints WARN lines (fix them in the edit list and re-render), the story piece by piece (read it), and writes
render_<name>/qa.txt plus render_<name>/qa_broll.jpg (every b-roll shot used: look at it).

What it checks, and the mistake that started each check:
  word cut at an edge     audio still voiced right at a piece's in/out point ("bang|er", "bought me th|is")
  ends mid-sentence       piece text doesn't end . ? !  -> shows what came next ("…heavy door, | whether you're")
  starts mid-sentence     the words just before the in-point don't end a sentence ("| was about 900 square feet")
  short fragment          a talking piece under 2 s or 4 words ("Just so you remember.")
  dead air                >0.8 s of silence before the first / after the last word (1.4 s before "Many old stations";
                          the pause before reaching for the camera at the end)
  sound at a cut          a short isolated sound next to a join (the noise at 0:33 in the button video)
  repeated words          the same 1-4 words twice in a row in the captions ("the song, the song")
  caption over silence    a caption word shown where nobody speaks (invented "specific"; captions running early)
  background noise        speech only a little louder than the room (heater fuzz on the Helmet Racer)
  instrument false start  a note, a gap, then the real start inside the first 1.5 s (Money for Nothing)
  instrument cut off      still playing at full level at the out-point with no fade
  b-roll shows a person   a face in a cutaway (shots of the user playing as b-roll)
  b-roll looks empty      a cutaway frame with far less detail than the rest of its clip (empty desk)
  b-roll over the opener  a cutaway starting in the first 2 s (the opener must be the user holding the object up)
"""
import glob, json, math, os, re, struct, subprocess, sys, tempfile
from common import *
import style

TMP = tempfile.mkdtemp()
def ts(x): return f"{int(x // 60)}:{x % 60:04.1f}"

def pcm(path, a, d, sr=16000):
    raw = subprocess.run([FF, "-v", "error", "-ss", f"{max(0, a):.3f}", "-t", f"{d:.3f}", "-i", path, "-map", "0:a:0",
                          "-ac", "1", "-ar", str(sr), "-f", "s16le", "-"], capture_output=True).stdout
    return struct.unpack(f"<{len(raw) // 2}h", raw)

def db(seg): return 20 * math.log10(math.sqrt(sum(x * x for x in seg) / max(1, len(seg))) / 32768 + 1e-9)
def levels(s, sr=16000, win=0.025):
    n = int(sr * win); return [db(s[i:i + n]) for i in range(0, len(s) - n + 1, n)]
def pct(v, q): v = sorted(v); return v[min(len(v) - 1, int(len(v) * q))] if v else -99

def whisper(path, a, b):
    if b - a < 0.3: return ""
    w = os.path.join(TMP, "w.wav")
    subprocess.run([FF, "-v", "error", "-y", "-ss", f"{max(0, a):.3f}", "-t", f"{b - max(0, a):.3f}", "-i", path,
                    "-map", "0:a:0", "-ac", "1", "-ar", "16000", w], check=True)
    o = subprocess.run(["whisper-cli", "-m", MODEL, "-f", w, "-np", "-nt"], capture_output=True, text=True).stdout
    return re.sub(r"\[[^\]]*\]|\([^)]*\)", "", " ".join(o.split())).strip()

ENDP = re.compile(r"[.?!][\"'”’)]*$")


def check_talk(path, a, b, at, first=False, last=False, idx=0):
    """Checks one talking piece (raw clip path, in, out; at = where it starts in the video).
    Returns (warnings, what whisper hears in it)."""
    W = []
    s = pcm(path, a - 0.5, b - a + 1.0)                  # piece plus 0.5 s either side
    lv = levels(s); k0, k1 = 20, len(lv) - 20            # 20 windows of 25 ms = 0.5 s
    inner = lv[k0:k1] or lv
    floor, loud = pct(inner, 0.10), pct(inner, 0.95)
    thr = max(floor + 10, loud - 22)
    voiced = lambda v: v > thr
    text = whisper(path, a, b)
    # word cut at an edge: voice in the last/first 75 ms inside AND in the 75 ms just outside
    if all(map(voiced, lv[k1 - 3:k1])) and any(map(voiced, lv[k1:k1 + 3])):
        W.append(f"piece {idx} at {ts(at + b - a)}: out {b} cuts through a word (voice continues after it) — move it into the next pause")
    if all(map(voiced, lv[k0:k0 + 3])) and any(map(voiced, lv[k0 - 3:k0])):
        W.append(f"piece {idx} at {ts(at)}: in {a} cuts into a word (voice just before it) — move it into the pause before")
    # sentence edges: listen across the cut — whisper ends any clip with a full stop, so check the punctuation
    # right after the piece's last word when the next 3 s are heard too (and before its first word likewise)
    nz = lambda w: re.sub(r"[^a-z0-9']", "", w.lower())
    words = text.split()
    if words:
        wide = whisper(path, a, b + 3.0).split()
        k = min((j for j in range(min(len(wide), len(words) + 3)) if nz(wide[j]) == nz(words[-1])),
                key=lambda j: abs(j - (len(words) - 1)), default=None)
        # the sentence goes on when the next word is lowercase (whisper capitalises a new sentence; "I" excepted)
        cont = k is not None and k + 1 < len(wide) and wide[k + 1][:1].islower()
        if not ENDP.search(text) or cont:
            nxt = " ".join(wide[k + 1:k + 8]) if k is not None else whisper(path, b, b + 3.0)
            W.append(f"piece {idx} at {ts(at + b - a)}: ends mid-sentence \"…{' '.join(words[-6:])}\" | it goes on: \"{nxt}\"")
    if not first and words:
        wide = whisper(path, a - 3.0, b).split()
        n_extra = len(wide) - len(words)
        k = min((j for j in range(max(0, n_extra - 3), len(wide)) if nz(wide[j]) == nz(words[0])),
                key=lambda j: abs(j - n_extra), default=None)
        if k is not None and k > 0 and not ENDP.search(wide[k - 1]) and wide[k][:1].islower():
            W.append(f"piece {idx} at {ts(at)}: starts mid-sentence — before it: \"…{' '.join(wide[max(0, k - 6):k])}\" | piece: \"{' '.join(words[:6])}…\"")
    if not first and (b - a < 2.0 or len(words) < 4):
        W.append(f"piece {idx} at {ts(at)}: short fragment ({b - a:.1f}s) \"{text}\" — does it stand on its own?")
    # dead air inside the piece
    on = [j for j in range(k0, k1) if voiced(lv[j])]
    if on:
        lead, trail = (on[0] - k0) * 0.025, (k1 - 1 - on[-1]) * 0.025
        if lead > 1.0:
            W.append(f"piece {idx} at {ts(at)}: {lead:.1f}s of silence before the first word — start it later (in ≈ {a + lead - 0.25:.2f})")
        if trail > (0.8 if last else 1.0):
            W.append(f"piece {idx} at {ts(at + b - a)}: {trail:.1f}s of silence after the last word — end it sooner (out ≈ {b - trail + 0.3:.2f})")
    return W, text


TAGS = {"cuts through a word": "edge", "cuts into a word": "edge", "ends mid-sentence": "ends", "starts mid-sentence": "starts",
        "short fragment": "fragment", "silence before the first word": "lead", "silence after the last word": "trail",
        "false start": "false_start", "still playing": "cut_off", "background noise": "noise"}
def tag(w): return next((v for k, v in TAGS.items() if k in w), None)


STOP = set("a an the and or but so of to in on at for with by from as is was are were be been it it's its i i'm my me "
           "you your this that these those there they them he she his her we our just like very really little bit lot kind sort "
           "thing things stuff".split())
def repeats(story):
    """The same phrase said twice anywhere in the video ("my friend Josh … from my friend Josh"):
    3+ word runs that occur in two places, ignoring runs made only of small words."""
    nz = lambda w: re.sub(r"[^a-z0-9']", "", w.lower())
    toks = [(i, at, nz(w), w.strip("\"'“”‘’(")[:1].isupper()) for i, at, text in story for w in text.split() if nz(w)]
    W, seen = [], set()
    for n in (5, 4, 3):
        pos = {}
        for k in range(len(toks) - n + 1):
            g = tuple(x[2] for x in toks[k:k + n])
            if sum(w not in STOP for w in g) < 2: continue
            if all(x[3] for x in toks[k:k + n] if x[2] not in STOP): continue   # a name or title ("It's Almost Dry"): fine to repeat
            pos.setdefault(g, []).append(k)
        for g, ks in pos.items():
            ks = [k for k in ks if k not in seen]
            if len(ks) > 1 and ks[-1] - ks[0] >= n:
                W.append(f"\"{' '.join(g)}\" is said twice (pieces {toks[ks[0]][0]} and {toks[ks[-1]][0]}) — keep one")
                for k in ks: seen.update(range(k, k + n))
    return W


def check_instrument(path, a, b, at, fade_out=None, idx=0):
    """An instrument take (riff): no false start, no cut-off at the end."""
    W = []
    lv = levels(pcm(path, a, min(1.6, b - a)))
    loud = max(lv) if lv else -99
    on = [v > loud - 15 for v in lv]
    if any(on):
        f0 = on.index(True)
        gap = next((g for g in range(f0, len(on) - 6) if not any(on[g:g + 6])), None)   # 0.15 s of near silence
        if gap is not None and any(on[gap + 6:]):
            r = gap + 6 + on[gap + 6:].index(True)
            W.append(f"piece {idx} (instrument) at {ts(at)}: false start — a note, a gap, then a restart at "
                     f"{a + r * 0.025:.2f} — set in ≈ {a + r * 0.025 - 0.05:.2f}")
    tail = levels(pcm(path, b - 0.2, 0.2)); body = levels(pcm(path, a, b - a))
    if tail and body and max(tail) > pct(body, 0.5) - 3 and not fade_out:
        W.append(f"piece {idx} (instrument) at {ts(at + b - a)}: still playing at full level at the out-point — end on the phrase's last note or add \"fade_out\"")
    return W


def main(edl_path):
    edl_path = os.path.abspath(edl_path)
    work = os.path.dirname(edl_path); name = os.path.splitext(os.path.basename(edl_path))[0]
    rdir = os.path.join(work, "render_" + name)
    edl = json.load(open(edl_path))
    def rebuild_timeline():  # renders made before timeline.json existed: rebuild it from the edit list
        A = json.load(open(os.path.join(work, "analysis.json"))); CL = A["clips"]; SRC = os.path.join(ROOT, A["src_dir"])
        phr = {q["id"]: (n, q) for n, c in CL.items() for q in c["phrases"]}
        ps, st, t = [], [], 0.0
        for s in edl["speech"]:
            src, a, b = (s["src"], s["in"], s["out"]) if "src" in s else (phr[s["phrase"]][0], phr[s["phrase"]][1]["in"], phr[s["phrase"]][1]["out"])
            ps.append({"src": src, "in": a, "out": b, "path": os.path.join(SRC, CL[src]["file"]),
                       "instrument": s.get("denoise", True) is False or s.get("caption") == ""})
            st.append(t); t += round((b - a) * FPS) / FPS
        en = st[1:] + [t]
        ov = [{"a": st[o["from"]] + o.get("start", 0.0), "b": (st[o["to"]] + o["end"]) if "end" in o else en[o["to"]],
               "broll": o.get("broll"), "image": o.get("image"), "offset": o.get("offset", 0.0),
               "path": os.path.join(SRC, CL[o["broll"]]["file"]) if o.get("broll") else None} for o in edl.get("overlays", [])
              if o.get("broll") or o.get("image")]
        return {"total": t, "starts": st, "ends": en, "silent": [i for i, s in enumerate(edl["speech"]) if s.get("silent")],
                "pieces": ps, "overlays": ov}
    _tl = os.path.join(rdir, "timeline.json")
    TL = json.load(open(_tl)) if os.path.exists(_tl) else rebuild_timeline()
    P, OV, ST = TL["pieces"], TL["overlays"], TL["starts"]

    warns, accepted = [], []
    def warn(s): warns.append(s)
    def signoff(i, W):   # a piece can accept a reviewed warning: "ok": ["ends"] (+ "ok_why": "...") in the edit list
        ok = edl["speech"][i].get("ok", []) if i < len(edl["speech"]) else []
        keep = [w for w in W if tag(w) not in ok]
        accepted.extend(f"{w}  [signed off: {edl['speech'][i].get('ok_why', 'no reason given')}]" for w in W if tag(w) in ok)
        return keep
    talk = [i for i, p in enumerate(P) if i not in TL["silent"] and not p["instrument"]]
    last_talk = talk[-1] if talk else -1
    story = []
    for i in talk:
        p = P[i]
        W, text = check_talk(p["path"], p["in"], p["out"], ST[i], first=(i == talk[0]), last=(i == last_talk), idx=i)
        warns += signoff(i, W); story.append((i, ST[i], text))
    okr = [x.lower() for x in edl.get("ok_repeats", [])]   # deliberate callbacks, e.g. "the gold standard"
    warns += [w for w in repeats(story) if not any(f'"{x}"' in w for x in okr)]
    for i, p in enumerate(P):
        if p["instrument"] and i not in TL["silent"]:
            warns += signoff(i, check_instrument(p["path"], p["in"], p["out"], ST[i], (edl["speech"][i] if i < len(edl["speech"]) else {}).get("fade_out"), i))

    # ---------- the rendered voice track (after denoise): noise, sounds at cuts ----------
    base = os.path.join(rdir, "base.mov")
    bs = pcm(base, 0, TL["total"]); blv = levels(bs, win=0.05)
    for i in talk:
        seg = blv[int(ST[i] / 0.05):int(TL["ends"][i] / 0.05)]
        if len(seg) < 20: continue
        snr = pct(seg, 0.90) - pct(seg, 0.10)
        if snr < 18 and "noise" not in edl["speech"][i].get("ok", []):
            warn(f"piece {i} at {ts(ST[i])}: background noise audible (speech only {snr:.0f} dB above the room) — "
                 f"try \"denoise\": 30 on the edit list, then listen for a watery voice")
    for i in range(1, len(P)):
        if P[i]["src"] == P[i - 1]["src"] and abs(P[i]["in"] - P[i - 1]["out"]) < 1e-3: continue
        if i in TL["silent"]: continue
        c = ST[i]; w = levels(pcm(base, c - 0.7, 1.4))
        fl = pct(w, 0.15); on = [v > fl + 14 for v in w]
        j = 0
        while j < len(on):      # an island of sound under 0.25 s with quiet either side
            if on[j]:
                e = j
                while e < len(on) and on[e]: e += 1
                near_cut = abs((j + e) / 2 * 0.025 - 0.7) < 0.35
                if near_cut and e - j <= 8 and j >= 6 and e <= len(on) - 6 and not any(on[j - 6:j]) and not any(on[e:e + 6]):
                    warn(f"cut {i - 1}|{i} at {ts(c)}: short isolated sound at {ts(c - 0.7 + j * 0.025)} (click, breath or word fragment) — listen")
                j = e
            else: j += 1

    # ---------- captions: repeats, words over silence ----------
    ev = []
    for l in open(os.path.join(rdir, "captions.ass")):
        if not l.startswith("Dialogue"): continue
        f = l.split(",", 9)
        t0, t1 = [sum(float(x) * m for x, m in zip(v.split(":"), (3600, 60, 1))) for v in (f[1], f[2])]
        tx = re.sub(r"\{[^}]*\}", "", f[9]).strip()
        cv = edl.get("cover")
        if ev and ev[-1][2] == tx and t0 - ev[-1][1] < 0.3 and (cv is None or ev[-1][1] - 0.05 <= cv <= t0 + 0.05):
            ev[-1][1] = t1; continue   # the cover frame splits one caption in two: not a repeat
        ev.append([t0, t1, tx])
    tok = [(e[0], re.sub(r"[^\w']", "", w.lower())) for e in ev for w in e[2].split()]
    # the user's own captions (Cutroom): wording and timing are deliberate
    hand = lambda t0: any(a - 0.02 <= t0 < b for a, b in TL.get("hand_captions", []))
    seen = set()
    for n in (4, 3, 2, 1):
        for k in range(len(tok) - 2 * n + 1):
            A_, B_ = [x[1] for x in tok[k:k + n]], [x[1] for x in tok[k + n:k + 2 * n]]
            if A_ == B_ and all(A_) and not any(hand(x[0]) for x in tok[k:k + 2 * n]) and not any(k + q in seen for q in range(2 * n)):
                warn(f"captions at {ts(tok[k][0])}: \"{' '.join(A_)}\" said twice in a row — cut the first one (or fix the caption)")
                seen.update(range(k, k + 2 * n))
    wav = os.path.join(TMP, "base.wav"); extract_wav(base, wav)
    env, step = envelope(wav); regs = voiced_regions(env, step, min_gap=0.12, min_len=0.05)
    for t0, t1, tx in ev:   # gross mistiming: no voice at all from 0.4 s before to 0.5 s after the word appears
        if t1 - t0 < 0.3 or hand(t0): continue
        if not any(ra < t0 + 0.5 and rb > t0 - 0.4 for ra, rb in regs):
            near = min((abs(ra - t0) for ra, rb in regs), default=9)
            warn(f"caption \"{tx}\" at {ts(t0)} appears with no voice near it (nearest {near:.1f}s away) — captions out of sync here")
    norm = lambda w: re.sub(r"[^a-z0-9']", "", w.lower())
    for fx in edl.get("fix", {}).values(): pass
    fixed = {norm(w) for v in edl.get("fix", {}).values() for w in v.split()}
    for i, st_, text in story:   # caption words the independent pass never heard (e.g. an invented "specific")
        if "caption" in edl["speech"][i]: continue   # hand-written caption: wording is deliberate
        heard = {norm(w) for w in text.split()} | fixed
        cap = [(t0, w) for t0, t1, tx in ev if st_ <= t0 < TL["ends"][i] for w in tx.split()]
        extra = [(t0, w) for t0, w in cap if not hand(t0) and len(norm(w)) >= 4 and norm(w) not in heard and not norm(w).isdigit()]
        for t0, w in extra:
            warn(f"caption \"{w}\" at {ts(t0)} wasn't heard in a second listen of piece {i} — invented or misheard? check it")

    # ---------- b-roll: people, empty frames, opener ----------
    STYLE = style.load()
    sheet = []
    for k, o in enumerate(OV):
        if STYLE["clean_open"] and o["a"] < 2.0:
            warn(f"overlay {k} starts at {ts(o['a'])}: covers the opening line — it must stay on the talking shot")
        if not o["broll"]: continue
        dur = float(subprocess.check_output([FP, "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", o["path"]]))
        d = o["b"] - o["a"]; spd = max(0.5, min(1.0, (dur - o["offset"]) / d)) if d > 0 else 1
        pts = [o["offset"] + spd * d * q for q in (0.1, 0.5, 0.9)]
        ref = [dur * q for q in (0.1, 0.3, 0.5, 0.7, 0.9)]
        def frame(t, tag):
            f = os.path.join(TMP, f"o{k}_{tag}.jpg")
            subprocess.run([FF, "-v", "error", "-y", "-ss", f"{t:.2f}", "-i", o["path"], "-frames:v", "1", "-vf",
                            "scale=320:-2", f], check=True); return f
        used = [frame(t, f"u{q}") for q, t in enumerate(pts)]
        refs = [frame(t, f"r{q}") for q, t in enumerate(ref)]
        def detail(f):
            r = subprocess.run([FF, "-v", "error", "-i", f, "-vf", "edgedetect=low=0.08:high=0.2,signalstats,metadata=print:key=lavfi.signalstats.YAVG:file=-",
                                "-f", "null", "-"], capture_output=True, text=True).stdout
            m = re.findall(r"YAVG=([\d.]+)", r); return float(m[-1]) if m else 0
        dr_ = [detail(f) for f in refs]; mx = max(dr_) or 1
        for f, t in zip(used, pts):
            if detail(f) < 0.3 * mx:
                warn(f"overlay {k} ({o['broll']} at {t:.1f}s): frame looks empty compared with the rest of the clip — check qa_broll.jpg")
        g = [json.loads(l) for l in subprocess.check_output([os.path.join(os.path.dirname(os.path.abspath(__file__)), "gaze"), *used], text=True).splitlines()]
        if not STYLE["broll_faces"] and any(r.get("face") and r.get("h", 0) > 0.06 for r in g):
            warn(f"overlay {k} ({o['broll']}): a person's face is in this cutaway — the style wants no people in b-roll")
        sheet.append((k, used))
    if sheet:
        ins, fc = [], []
        for r, (k, fs) in enumerate(sheet):
            for f in fs: ins += ["-i", f]
        n = len(ins) // 2
        lab = [f"[{j}:v]scale=200:356,drawtext=fontfile=/System/Library/Fonts/Helvetica.ttc:text='ov{sheet[j // 3][0]}':fontsize=18:fontcolor=yellow:x=4:y=4" for j in range(n)]
        if n == 1: fc = lab[0]
        else:
            fc = ";".join(f"{l}[s{j}]" for j, l in enumerate(lab)) + ";" + "".join(f"[s{j}]" for j in range(n)) + \
                 f"xstack=inputs={n}:layout=" + "|".join(f"{(j % 3) * 200}_{(j // 3) * 356}" for j in range(n)) + ":fill=black"
        subprocess.run([FF, "-v", "error", "-y", *ins, "-filter_complex", fc, "-frames:v", "1",
                        os.path.join(rdir, "qa_broll.jpg")], check=False)

    # ---------- report ----------
    out = [f"QA {os.path.relpath(edl_path, ROOT)} — {len(warns)} warning(s)"] + [f"WARN {w}" for w in warns]
    out += [f"ok   {w}" for w in accepted]
    out += ["story (read it top to bottom: does each line follow from the last?):"] + [f"  {ts(t)} [{i}] {x}" for i, t, x in story]
    if sheet: out.append(f"b-roll sheet: {os.path.relpath(os.path.join(rdir, 'qa_broll.jpg'), ROOT)} (look at every frame)")
    open(os.path.join(rdir, "qa.txt"), "w").write("\n".join(out) + "\n")
    print("\n".join(out))


if __name__ == "__main__":
    main(sys.argv[1])
