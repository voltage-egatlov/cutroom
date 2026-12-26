#!/usr/bin/env python3
"""Caption words for an edit list, kept so Cutroom shows (and lets the user edit) the captions render.py burns in.

Usage: python3 07_scripts/pipeline/captions.py 02_work/<episode>/edit.json [--text]
  --text: also print the captions of each piece as one line, to proofread ("fix" applied, the user's changes included)
Listens to the parts of the cut that haven't been heard yet and updates 02_work/<episode>/captions.json
(captions_<name>.json for an edit list called <name>.json). render.py calls the same code.

captions.json is automatic, never edited by hand. All times are seconds in the source clip, so captions follow
their footage when pieces are trimmed, split or moved:
  "done":   {clip: [[a, b, caption or null], ...]}   what has been heard (caption = the piece's hand-written "caption")
  "words":  {clip: [[a, b, word], ...]}              as heard, before spelling fixes
  "fix", "per": the edit list's "fix" and the style's words per caption that "blocks" was made with
  "blocks": {clip: [[a, b, text], ...]}              what is shown: fixes applied, tiny words joined to a neighbour

The user's own changes are the edit list's "captions": [{"src", "in", "out", "text", "covers": [[a, b], ...]}, ...]
  "covers" = the automatic blocks it stands in for (none for an added word); "hidden": true = not shown.
Sections the user had heard again are its "heard_again": [{"src", "in", "out", "words": [[a, b, word], ...]}, ...]
  these words replace the heard ones there, before fixes ("again" in captions.json = the list "blocks" was made with).
The placing rules (`place`) are mirrored in Cutroom's Models/Captions.swift: change both together.
"""
import difflib, fcntl, json, os, re, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor
from common import *
import style

FADE = 0.04  # audio fade at every cut (no clicks)


def resolve(edl, clips):
    """speech -> [(clip, in, out)]"""
    phr = {p["id"]: (n, p) for n, c in clips.items() for p in c["phrases"]}
    out = []
    for s in edl["speech"]:
        if "phrase" in s:
            n, p = phr[s["phrase"]]; out.append((n, s.get("in", p["in"]), s.get("out", p["out"])))
        else:
            out.append((s["src"], s["in"], s["out"]))
    return out


def voice_chain(edl, pieces, i, dr):
    """The audio filter of piece i, `dr` seconds long: denoise, fades at real cuts, padding."""
    s, (src, a, b) = edl["speech"][i], pieces[i]
    contig_in = i > 0 and pieces[i-1][0] == src and abs(pieces[i-1][2] - a) < 1e-3
    contig_out = i + 1 < len(pieces) and pieces[i+1][0] == src and abs(pieces[i+1][1] - b) < 1e-3
    fi = "" if contig_in else f"afade=t=in:d={FADE},"
    fo = "" if contig_out else f"afade=t=out:st={max(0, dr - FADE):.3f}:d={FADE},"
    if s.get("fade_out"):  # e.g. music/playback that should die away, not stop dead
        fo = f"afade=t=out:st={max(0, dr - s['fade_out']):.3f}:d={s['fade_out']},"
    if s.get("silent"):
        fi, fo = "volume=0,", ""
    # steady background noise (heater, fan): cut rumble, then an FFT denoiser that tracks the noise floor.
    # On by default; "denoise": false on the edit list or on a piece (e.g. an instrument take) turns it off.
    dn = edl.get("denoise", True) and s.get("denoise", True) and not s.get("silent")
    # a number = strong mode for loud low rumble: that many dB of reduction, higher cut, noise floor assumed at -25 dB
    strong = type(edl.get("denoise")) in (int, float)
    hp, nr, floor = (110, edl["denoise"], -25) if strong else (70, 12, -45)
    dn = f"highpass=f={hp},afftdn=nr={nr}:nf={floor}:tn=1," if dn else ""
    return f"aresample=48000,{dn}atrim=duration={dr},{fi}{fo}apad,atrim=duration={dr}"


# ---------- what has been heard ----------
def path_for(edl_path):
    name = os.path.splitext(os.path.basename(edl_path))[0]
    return os.path.join(os.path.dirname(edl_path), "captions.json" if name == "edit" else f"captions_{name}.json")


def _uncovered(done, a, b, cap):
    """parts of a..b not heard yet with this hand-written caption (None = as spoken)"""
    gaps = [(a, b)]
    for x, y, c in done:
        if c != cap: continue
        gaps = [g for lo, hi in gaps for g in ((lo, min(hi, x)), (max(lo, y), hi)) if g[1] - g[0] > 0.02]
    return gaps


def ensure(edl_path, edl=None, clips=None):
    """Brings captions.json up to date with the cut and returns it."""
    work = os.path.dirname(os.path.abspath(edl_path))
    if edl is None: edl = json.load(open(edl_path))
    A = json.load(open(os.path.join(work, "analysis.json")))
    clips = clips or A["clips"]; srcdir = os.path.join(ROOT, A["src_dir"])
    path = path_for(os.path.abspath(edl_path))
    lock = os.open(work, os.O_RDONLY); fcntl.flock(lock, fcntl.LOCK_EX)  # the app and a render may both ask
    try:
        try: C = json.load(open(path))
        except (FileNotFoundError, ValueError): C = {}
        before = json.dumps(C, sort_keys=True)
        done, words = C.get("done", {}), C.get("words", {})
        pieces = resolve(edl, clips)
        todo = {}
        for i, (src, a, b) in enumerate(pieces):
            if edl["speech"][i].get("silent"): continue
            gaps = _uncovered(done.get(src, []), a, b, edl["speech"][i].get("caption"))
            if gaps: todo[i] = gaps
        if todo:
            for i, ws in _listen(edl, pieces, clips, srcdir, set(todo)).items():
                src, a, b = pieces[i]; cap = edl["speech"][i].get("caption")
                same = [d for d in done.get(src, []) if d[2] == cap and d[0] < b and d[1] > a]
                old = [w for w in words.get(src, []) if a <= (w[0] + w[1]) / 2 < b]
                rest = [w for w in words.get(src, []) if not a <= (w[0] + w[1]) / 2 < b]
                if same and cap is None:
                    covers = [c for m in edl.get("captions", []) if m["src"] == src for c in m.get("covers", [])]
                    for x, y in todo[i]: old = _stitch(old, ws, x, y, covers)
                    ws = old
                words[src] = sorted(rest + ws)
                spans = []
                for x, y, c in done.get(src, []):  # this caption now owns a..b
                    if c == cap: spans.append([x, y, c]); continue
                    spans += [[p, q, c] for p, q in ((x, min(y, a)), (max(x, b), y)) if q - p > 0.02]
                spans = sorted(spans + [[a, b, cap]], key=lambda s: (s[2] is not None, s[2] or "", s[0]))
                merged = []
                for s in spans:
                    if merged and merged[-1][2] == s[2] is None and s[0] <= merged[-1][1] + 0.02:
                        merged[-1][1] = max(merged[-1][1], s[1])
                    else: merged.append(list(s))
                done[src] = merged
        fix = edl.get("fix", {})
        cap = style.load()["captions"]; per = cap["words"]
        # more words at once must still fit the safe width (a letter is about half as wide as it's high)
        fit = int(900 / (cap["size"] * 0.5 * cap["stretch"][0] / 100))
        C = {"done": done, "words": words, "fix": fix, "per": per,
             "blocks": {s: _blocks(w, fix, per, fit) for s, w in _with_again(words, edl).items()}}
        if edl.get("heard_again"): C["again"] = edl["heard_again"]
        if json.dumps(C, sort_keys=True) != before:
            tmp = path + ".tmp"
            with open(tmp, "w") as f: json.dump(C, f, ensure_ascii=False, sort_keys=True)
            os.replace(tmp, path)
        return C
    finally:
        os.close(lock)


def _stitch(old, new, x, y, covers):
    """The piece was heard before except x..y: keep the old words around that and take the new ones in it.
    Joined where both heard the same word, not by time: the last words before an old edge come out slightly
    mistimed. Words the user has changed keep their old times, so the changes still sit on them."""
    mid = lambda w: (w[0] + w[1]) / 2
    pairs = {}
    sm = difflib.SequenceMatcher(a=[_norm(w[2]) for w in old], b=[_norm(w[2]) for w in new], autojunk=False)
    for blk in sm.get_matching_blocks():
        for q in range(blk.size):
            if abs(old[blk.a + q][0] - new[blk.b + q][0]) < 1.5: pairs[blk.a + q] = blk.b + q
    left = [k for k, w in enumerate(old) if mid(w) < x]; right = [k for k, w in enumerate(old) if mid(w) >= y]
    changed = {k for k, w in enumerate(old) if any(c[0] <= mid(w) < c[1] for c in covers)}
    lo, hi, head, tail = 0, len(new), [], []
    if left:
        # the word at the old edge may have been cut off, so join at the one before it, or after the last changed one
        keep = max([k for k in left if k in changed], default=-1)
        joins = [k for k in left if k in pairs and k >= keep and (k < left[-1] or k == keep)]
        if joins:
            k = keep if keep in joins else joins[-1]
            head, lo = old[:k + 1], pairs[k] + 1
        else:
            head = old[:max(keep + 1, len(left) - 1)]
            lo = next((n for n, w in enumerate(new) if mid(w) >= (head[-1][1] if head else 0)), len(new))
    if right:
        keep = min([k for k in right if k in changed], default=len(old))
        joins = [k for k in right if k in pairs and k <= keep and (k > right[0] or k == keep)]
        if joins:
            k = keep if keep in joins else joins[0]
            tail, hi = old[k:], pairs[k]
        else:
            tail = old[min(keep, right[0] + 1):]
            hi = next((n for n, w in enumerate(new) if tail and mid(w) >= tail[0][0]), len(new))
    out = [list(w) for w in head + new[lo:max(lo, hi)] + tail]
    for p, w in zip(out, out[1:]):  # mistimed edge words must not swap places
        if w[0] < p[0] + 0.1: w[0] = round(p[0] + 0.1, 3); w[1] = max(w[1], round(w[0] + 0.08, 3))
    return out


def _norm(x): return re.sub(r"[^a-z0-9&']", "", x.lower())


# ---------- a section heard again ----------
def _with_again(words, edl):
    """the heard words, with the sections the user had heard again (edit list "heard_again") in place"""
    words = dict(words)
    for g in edl.get("heard_again", []):
        rest = [w for w in words.get(g["src"], []) if not g["in"] <= (w[0] + w[1]) / 2 < g["out"]]
        words[g["src"]] = sorted(rest + g["words"])
    return words


# ways to listen to a section: seconds of the clip around it, denoised like the cut or not, and how the names the user
# gave are put to whisper (some it only picks up as a bare word, others only inside a sentence)
VIEWS = [(2.0, True, "In this video: {}."), (4.0, True, "In this video: {}."), (4.0, False, "In this video: {}."), (2.0, True, "{}")]


def again(edl_path, parts, hint=""):
    """Listens to parts of the cut ([[clip, a, b], ...]) once more, in different ways: the same sound heard the same
    way would only give the same words. Changes nothing. Returns what it says now and the readings that differ:
    {"now": text, "readings": [{"text", "parts": [{"src", "in", "out", "words"}, ...]}, ...]}"""
    edl = json.load(open(edl_path)); C = ensure(edl_path, edl)
    A = json.load(open(os.path.join(os.path.dirname(os.path.abspath(edl_path)), "analysis.json")))
    clips, srcdir, fix = A["clips"], os.path.join(ROOT, A["src_dir"]), edl.get("fix", {})
    have = _with_again(C["words"], edl)
    mid = lambda w: (w[0] + w[1]) / 2
    joined = []
    for src, a, b in parts:  # neighbouring pieces of one clip are heard in one go
        if joined and joined[-1][0] == src and abs(joined[-1][2] - a) < 0.02: joined[-1][2] = b
        else: joined.append([src, a, b])
    hint = " ".join(hint.split())
    views = VIEWS if hint else VIEWS[:3]

    def hear(part, view, stem):
        (src, a, b), (around, dn, ask) = part, view
        opts = ["--prompt", ask.format(hint)] if hint else []
        lo, hi = max(0.0, a - around), min(clips[src]["dur"], b + around)
        one = {"speech": [{}], "denoise": edl.get("denoise", True) if dn else False}
        new = [w for _, w in _group(one, [(src, lo, hi)], clips, srcdir, [0], stem, opts)]
        old = [w for w in have.get(src, []) if lo <= mid(w) < hi]
        left = [w for w in old if mid(w) < a]; right = [w for w in old if mid(w) >= b]
        ws = _stitch(old, new, a, b, left[-1:] + right[:1])  # the words on either side stay exactly as they are
        ws = ws[len(left):len(ws) - len(right)]
        ws = [w for w in ws if a - 0.3 <= mid(w) < b + 0.3]
        lim = b  # edge words come out slightly mistimed: keep them all inside the section, in order
        for w in reversed(ws):
            if w[1] > lim: w[1] = lim
            if w[0] > w[1] - 0.08: w[0] = round(w[1] - 0.08, 3)
            lim = w[0]
        lim = a
        for w in ws:
            if w[0] < lim: w[0] = lim
            if w[1] < w[0] + 0.08: w[1] = round(w[0] + 0.08, 3)
            lim = w[0] + 0.08
        return {"src": src, "in": a, "out": b, "words": ws}

    with tempfile.TemporaryDirectory() as td, ThreadPoolExecutor(3) as pool:
        jobs = [[pool.submit(hear, p, v, os.path.join(td, f"{k}_{n}")) for n, p in enumerate(joined)] for k, v in enumerate(views)]
        heard, failed = [], None
        for js in jobs:  # one way failing doesn't spoil the others
            try: heard.append([j.result() for j in js])
            except (subprocess.CalledProcessError, ValueError, OSError) as e: failed = e
    if not heard: raise failed
    say = lambda ps: " ".join(w[2] for p in ps for w in _fixed(p["words"], fix))
    now = [{"words": [w for w in have.get(s, []) if a <= mid(w) < b]} for s, a, b in joined]
    out, seen = [], {_norm(say(now)), ""}
    for ps in heard:
        if (key := _norm(say(ps))) in seen: continue
        if len(say(ps).split()) < len(say(now).split()) / 2: continue  # lost most of it: nothing to offer
        seen.add(key); out.append({"text": say(ps), "parts": ps})
    return {"now": say(now), "readings": out}


# ---------- listening: transcribe each piece alone (accurate text), time words by the voice itself ----------
def _listen(edl, pieces, clips, srcdir, need):
    """{piece: [[a, b, word]]} in source-clip seconds, for the pieces in `need`"""
    speech = edl["speech"]
    # transcribe in groups of >=1.5 s (whisper mishears very short clips on their own)
    groups, g = [], []
    capd = lambda j: "caption" in speech[j]
    length = lambda js: sum(pieces[j][2] - pieces[j][1] for j in js)
    for i in range(len(pieces)):
        if speech[i].get("silent"): continue
        if g and capd(i) != capd(g[-1]):  # hand-captioned pieces are grouped only with each other
            groups.append(g); g = []
        g.append(i)
        if length(g) >= 1.5:
            groups.append(g); g = []
    if g:
        if groups and capd(groups[-1][-1]) == capd(g[0]): groups[-1] += g
        else: groups.append(g)
    out = {i: [] for i in need}
    with tempfile.TemporaryDirectory() as td, ThreadPoolExecutor(3) as pool:
        jobs = [pool.submit(_group, edl, pieces, clips, srcdir, g, os.path.join(td, f"g{k:02d}"))
                for k, g in enumerate(groups) if need & set(g)]
        for j in jobs:
            for i, w in j.result():
                if i in out: out[i].append(w)
    return out


TURNS = 3  # whisper runs at once on this Mac, over every episode and render together: more only slow each other down


def _whisper(args, **kw):
    """runs whisper-cli when it's this one's turn"""
    held = None
    try:
        while held is None:
            for k in range(TURNS):
                fd = os.open(os.path.join(tempfile.gettempdir(), f"cutroom-whisper-{k}.lock"), os.O_CREAT | os.O_RDWR, 0o600)
                try: fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB); held = fd; break
                except BlockingIOError: os.close(fd)
            else: time.sleep(0.1)
        return subprocess.run([WHISPER, "-m", MODEL, *args], check=True, **kw)
    finally:
        if held is not None: os.close(held)


def _group(edl, pieces, clips, srcdir, g, stem, hint=()):
    """`hint`: extra whisper options"""
    speech = edl["speech"]
    wav, starts, t, ins, graph = stem + ".wav", [], 0.0, [], []
    for k, i in enumerate(g):
        src, a, b = pieces[i]; dr = max(1, round((b - a) * FPS)) / FPS
        ins += ["-ss", f"{a}", "-t", f"{b - a + 0.1}", "-i", os.path.join(srcdir, clips[src]["file"])]
        graph.append(f"[{k}:a:0]{voice_chain(edl, pieces, i, dr)},aformat=sample_fmts=s16[a{k}]")
        starts.append(t); t += dr
    run([FF, "-v", "error", "-y", *ins, "-filter_complex",
         ";".join(graph) + ";" + "".join(f"[a{k}]" for k in range(len(g))) + f"concat=n={len(g)}:v=0:a=1[a]",
         "-map", "[a]", "-c:a", "pcm_s16le", stem + "_48k.wav"])
    # mono in its own step, from 16-bit: done in the graph above, ffmpeg mixes down at another level
    run([FF, "-v", "error", "-y", "-i", stem + "_48k.wav", "-ac", "1", "-ar", "16000", wav])
    total = t
    # word-level timing straight from whisper (-ml 1 -sow = one segment per word)
    _whisper(["-f", wav, "-oj", "-of", stem, "-np", "-ml", "1", "-sow", *hint],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    segs = [(x["offsets"]["from"] / 1000, x["offsets"]["to"] / 1000, x["text"].strip())
            for x in json.load(open(stem + ".json"))["transcription"]]
    segs = [(a_, b_, re.sub(r"\[[^\]]*\]|\([^)]*\)", "", t_).strip()) for a_, b_, t_ in segs]
    segs = [x for x in segs if x[2]]
    # whisper's word-level mode drops capitals and sometimes words: take the words from a normal pass
    # and give each the time of its match in the word-level pass (unmatched words are spaced between)
    # (plain text output: the JSON output of this pass comes back all lowercase)
    full = _whisper(["-f", wav, "-np", "-nt", *hint], capture_output=True, text=True).stdout
    full = re.sub(r"\[[^\]]*\]|\([^)]*\)", "", " ".join(full.split())).split()
    if not full:  # only "[Music]" and the like: nobody speaks here
        segs = []
    else:
        nz = lambda x: re.sub(r"[^a-z0-9&$]", "", x.lower())
        sm = difflib.SequenceMatcher(a=[nz(x[2]) for x in segs], b=[nz(x) for x in full], autojunk=False)
        tm = [None] * len(full)
        for blk in sm.get_matching_blocks():
            for q in range(blk.size): tm[blk.b + q] = segs[blk.a + q][:2]
        known = [q for q in range(len(full)) if tm[q]]
        if known:
            for q in range(len(full)):
                if tm[q]: continue
                lo = max([k for k in known if k < q], default=None); hi = min([k for k in known if k > q], default=None)
                t0 = tm[lo][1] if lo is not None else max(0.0, tm[hi][0] - 0.3)
                t1 = tm[hi][0] if hi is not None else t0 + 0.3
                gap = list(range(lo + 1 if lo is not None else 0, hi if hi is not None else len(full)))
                w = (t1 - t0) / max(1, len(gap)); j = gap.index(q)
                tm[q] = (t0 + w * j, t0 + w * (j + 1))
            segs = [(tm[q][0], tm[q][1], full[q]) for q in range(len(full))]
    sp = []  # a segment holding several words shares its time evenly
    for a_, b_, t_ in segs:
        parts = t_.split()
        for k_, w_ in enumerate(parts):
            sp.append((a_ + (b_ - a_) * k_ / len(parts), a_ + (b_ - a_) * (k_ + 1) / len(parts), w_))
    segs = [(a_, b_, re.sub(r"^i(?=$|['’])", "I", t_)) for a_, b_, t_ in sp]
    env, step = envelope(wav)
    regs = voiced_regions(env, step, min_gap=0.12, min_len=0.05) or [[0.0, total]]
    if "caption" in speech[g[0]]:
        # hand-written: the wording is the user's, the times come from the words as heard
        text = re.sub(r"\[[^\]]*\]|\([^)]*\)", "", " ".join(speech[j]["caption"] for j in g))
        ws = text.split()
        # match on fixed spellings, but keep what was written: the fixes are applied when the blocks are made
        timed = _timed([w[2] for w in _fixed([[0, 0, w] for w in ws], edl.get("fix", {}))],
                       _fixed(segs, edl.get("fix", {})), regs)
        if len(timed) == len(ws): timed = [[a_, b_, w] for (a_, b_, _), w in zip(timed, ws)]
    else:
        timed = _timed([x[2] for x in segs], segs, regs)
    out = []
    for a_, b_, w in timed:  # group time -> clip time
        k = max(q for q in range(len(g)) if starts[q] <= a_ + 1e-6)
        off = pieces[g[k]][1] - starts[k]
        out.append((g[k], [round(a_ + off, 3), round(b_ + off, 3), w]))
    return out


def _timed(ws, segs, regs):
    """each written word with its time, from the heard words `segs` and the voiced stretches `regs`"""
    if not ws: return []

    def snap(t):  # a word never starts inside a pause: move it to where the voice comes back
        for ra, rb in regs:
            if ra - 0.05 <= t <= rb: return t
            if t < ra: return ra if ra - t < 1.0 else t   # whisper's word times drift up to ~1 s into a pause
        return t
    match = segs if len(ws) == len(segs) else None
    if match is None:  # e.g. a hand caption: find each written word among the heard ones, in order
        match, k_ = [], 0
        for w in ws:
            while k_ < len(segs) and _norm(segs[k_][2]) != _norm(w): k_ += 1
            if k_ == len(segs): match = None; break
            match.append(segs[k_]); k_ += 1
    out = []
    if match:  # use whisper's own times
        prev = None
        for k_, ((t0, t1, _), w) in enumerate(zip(match, ws)):
            t0 = snap(t0)
            # whisper puts a group's first word at 0 even when the piece opens on a pause: start it with the voice
            if k_ == 0 and t0 < regs[0][0] < t0 + 2.0: t0 = regs[0][0]
            if prev is not None and t0 < prev + 0.1: t0 = prev + 0.1  # never run ahead of the word before
            prev = t0
            out.append([t0, max(t1, t0 + 0.08), w])
        return out
    # fallback (word count differs): lay words along the voiced time, weighted by length
    print(f"captions: \"{' '.join(ws[:5])}…\" timed by estimate ({len(ws)} words vs {len(segs)} heard)")
    total_v = sum(rb - ra for ra, rb in regs)
    wt = [len(re.sub(r"[^\w&']", "", w)) + 1.5 for w in ws]; tot = sum(wt)

    def at(frac):
        x = frac * total_v
        for ra, rb in regs:
            if x <= rb - ra: return ra + x
            x -= rb - ra
        return regs[-1][1]
    acc = 0.0
    for w, k in zip(ws, wt):
        t0 = at(acc / tot); acc += k
        out.append([t0, at(acc / tot), w])
    return out


# ---------- what is shown ----------
def _fixed(words, fix):
    """spelling fixes applied word by word, so every word keeps its own time"""
    ws = [list(w) for w in words]
    plain = lambda x: re.sub(r"[^\w&'$]", "", x).lower()  # hyphens/punctuation ignored on both sides ("Six-Day," = "Six Day")
    for bad, good in fix.items():
        bt, gt = [plain(x) for x in bad.split()], good.split()
        k = 0
        while bt and k + len(bt) <= len(ws):
            if [plain(x[2]) for x in ws[k:k + len(bt)]] == bt:
                a, b = ws[k][0], ws[k + len(bt) - 1][1]
                tail = re.sub(r"^.*?([,.?!;:]*)$", r"\1", ws[k + len(bt) - 1][2])
                ws[k:k + len(bt)] = [[a + (b - a) * q / len(gt), a + (b - a) * (q + 1) / len(gt),
                                      w + (tail if q == len(gt) - 1 else "")] for q, w in enumerate(gt)]
                k += len(gt)
            else:
                k += 1
    return ws


def _blocks(words, fix, per=1, fit=99):
    """one word at a time; a tiny word ("a", "of") rides with its neighbour so nothing flashes.
    `per` > 1: up to that many words together, within `fit` letters, never across a pause or the end of a sentence"""
    if per > 1: return _phrases(_fixed(words, fix), per, fit)
    chunks = []
    for a, b, w in _fixed(words, fix):
        w = re.sub(r"[,.?!;:]+$", "", re.sub(r"[\"“”]", "", w))
        if not w: continue
        c = chunks[-1] if chunks else None
        if c and c[3] == 1 and c[1] - c[0] < 0.18 and len(c[2]) + len(w) <= 9 and 0 <= a - c[0] and a - c[1] < 0.1:
            c[1], c[2], c[3] = b, c[2] + " " + w, 2
        else:
            chunks.append([a, b, w, 1])
    return [[round(a, 3), round(b, 3), w] for a, b, w, _ in chunks]


# words that belong with what comes next: a caption shouldn't end on one
LEAN = set("""a an the this that these those my your his her its our their some any no every each one of to in on at by for from
with into onto over under about as and or but so if when while because than then which who whose where what how i you he she it we
they is are was were be been am i'm it's that's there's i've they've we've you've don't didn't can't won't not very really just have
has had do does did will would can could should might""".split())


def _phrases(words, per, fit):
    """up to `per` words together, split where the phrase does: the best set of breaks in each unbroken run of speech"""
    runs, full = [], True
    for a, b, w in words:
        ends, comma = bool(re.search(r"[.?!][\"”]?$", w)), bool(re.search(r"[,;:]$", w))
        w = re.sub(r"[,.?!;:]+$", "", re.sub(r"[\"“”]", "", w))
        if not w:
            full = full or ends; continue
        last = runs[-1][-1] if runs else None
        pause = 1.0 if w[:1].isdigit() and last and last[2][:1].isupper() else 0.4  # "Vega 2" stays together
        if full or not (0 <= a - last[0] and a - last[1] < pause): runs.append([])
        runs[-1].append((a, b, w, comma)); full = ends
    out = []
    for r in runs:
        n = len(r); best = [(0.0, 0)] + [(1e9, 0)] * n  # best[k] = (cost of the first k words, where their last caption starts)
        for k in range(1, n + 1):
            for j in range(max(0, k - per), k):
                if k - j > 1 and len(" ".join(x[2] for x in r[j:k])) > fit: continue
                cost = best[j][0] + 1 + 0.25 * (per - (k - j)) ** 2 / per  # few captions, evenly filled
                if any(x[3] for x in r[j:k - 1]): cost += 1.0              # runs over a comma
                if k < n and not r[k - 1][3]:
                    if r[k - 1][2].lower().replace("’", "'") in LEAN: cost += 1.2
                    if r[k - 1][2][:1].isupper() and r[k][2][:1].isupper() and r[k - 1][2] != "I": cost += 0.8  # inside a name
                if r[k - 1][1] - r[j][0] < 0.3: cost += 0.8                # gone before it's read
                if cost < best[k][0]: best[k] = (cost, j)
        cuts, k = [], n
        while k: cuts.append((best[k][1], k)); k = best[k][1]
        out += [[round(r[j][0], 3), round(r[k - 1][1], 3), " ".join(x[2] for x in r[j:k])] for j, k in reversed(cuts)]
    return out


SHORT, ROOM, SHIFT = 0.2, 0.25, 0.1  # a caption shown for less than SHORT takes up to SHIFT from a neighbour that keeps ROOM


def place(edl, pieces, starts, ends, C):
    """[(start, end, text, by hand)] on the finished timeline. Mirrored in Cutroom's Models/Captions.swift."""
    mine = edl.get("captions", [])
    out = []
    for i, (src, pa, pb) in enumerate(pieces):
        if edl["speech"][i].get("silent"): continue
        covers = [c for m in mine if m["src"] == src for c in m.get("covers", [])]
        items = [(a, b, tx, False) for a, b, tx in C["blocks"].get(src, [])
                 if not any(x <= (a + b) / 2 < y for x, y in covers)]
        items += [(m["in"], m["out"], m["text"], True) for m in mine if m["src"] == src and not m.get("hidden")]
        joined_in = i > 0 and pieces[i-1][0] == src and abs(pieces[i-1][2] - pa) < 1e-3
        joined_out = i + 1 < len(pieces) and pieces[i+1][0] == src and abs(pieces[i+1][1] - pb) < 1e-3
        for a, b, tx, hand in items:
            if not pa <= (a + b) / 2 < pb: continue  # a caption belongs to the piece that holds its middle
            t0, t1 = starts[i] + a - pa, starts[i] + b - pa
            out.append([t0 if joined_in else max(t0, starts[i]), t1 if joined_out else min(t1, ends[i]), tx, hand,
                        not hand or b >= pb - 0.02])
    out.sort(key=lambda e: e[0])
    for k, e in enumerate(out):
        nxt = out[k + 1][0] if k + 1 < len(out) else ends[-1]
        if e[4]:  # automatic, or runs to the end of its piece: stay up until the next word if it's close, else linger
            e[1] = nxt if k + 1 < len(out) and nxt - e[1] < 0.4 else e[1] + 0.15
        e[1] = min(e[1], nxt); e[0] = max(0.0, e[0])
    for k, e in enumerate(out):  # nothing flashes by; the user's own timing stays
        if e[3] or e[1] - e[0] <= 0.01: continue
        n = out[k + 1] if k + 1 < len(out) else None
        if n and not n[3] and abs(n[0] - e[1]) < 1e-6:
            d = min(SHORT - (e[1] - e[0]), SHIFT, n[1] - n[0] - ROOM)
            if d > 0: e[1] += d; n[0] += d
        p = out[k - 1] if k else None
        if p and not p[3] and abs(p[1] - e[0]) < 1e-6:
            d = min(SHORT - (e[1] - e[0]), SHIFT, p[1] - p[0] - ROOM)
            if d > 0: e[0] -= d; p[1] -= d
    return [tuple(e[:4]) for e in out if e[1] - e[0] > 0.01]


def text(edl_path, C):
    """what the captions of each piece say, one line per piece"""
    edl = json.load(open(edl_path))
    work = os.path.dirname(os.path.abspath(edl_path))
    pieces = resolve(edl, json.load(open(os.path.join(work, "analysis.json")))["clips"])
    starts, ends, t = [], [], 0.0
    for _, a, b in pieces: starts.append(t); t += b - a; ends.append(t)
    lines = [[] for _ in pieces]
    for a, b, w, _ in place(edl, pieces, starts, ends, C):
        lines[max(i for i, s in enumerate(starts) if s <= (a + b) / 2)].append(w)
    return [f"[{i}] {' '.join(l)}" for i, l in enumerate(lines) if l]


if __name__ == "__main__":
    if "--again" in sys.argv:  # Cutroom: edit.json --again '[["clip", a, b], ...]' [names it should know]
        path_, _, parts_, *hint_ = sys.argv[1:]
        print(json.dumps(again(path_, json.loads(parts_), " ".join(hint_)), ensure_ascii=False)); sys.exit()
    path_ = [a for a in sys.argv[1:] if not a.startswith("--")][0]
    C_ = ensure(path_)
    print(f"captions: {sum(len(v) for v in C_['blocks'].values())} blocks")
    if "--text" in sys.argv: print("\n".join(text(path_, C_)))
