#!/usr/bin/env python3
"""Step 1: look at every clip in an episode folder.

Usage: python3 07_scripts/pipeline/analyze.py 01_raw/<episode> [--gaze-only | --voiced-only] [--progress]
  --gaze-only: only (re)compute look-aways for an already-analysed episode
  --voiced-only: only (re)compute "voiced" for an already-analysed episode (from audio/<clip>.wav)
  --progress: print "PROGRESS <k>/<n> <clip>" before each clip and "PROGRESS <n>/<n> done" at the end
Writes to 02_work/<episode>/:
  analysis.json   per clip: size, HDR, auto white balance, kind (talk/broll), words, phrases,
                  and for talking clips "away": spans where the speaker looks away (e.g. at notes),
                  "voiced": [[a, b], ...] voice regions in seconds (empty without audio)
  transcript.md   readable phrase list with IDs (P<clip#>-<n>) to build edl.json from
  thumbs/*.jpg    4-frame contact sheet per clip so the editor can see what's in it
"""
import json, os, re, sys
from common import *

src_dir = os.path.abspath([a for a in sys.argv[1:] if not a.startswith("--")][0])
episode = os.path.basename(src_dir.rstrip("/"))
work = os.path.join(ROOT, "02_work", episode)
os.makedirs(os.path.join(work, "audio"), exist_ok=True)
os.makedirs(os.path.join(work, "thumbs"), exist_ok=True)


def write_md(analysis):
    md = [f"# Transcript — {episode}", "",
          "Phrases are speech runs split at pauses ≥0.32 s; in/out are already trimmed to the voice.",
          "Use phrase IDs in edl.json; to keep only part of a long phrase, set \"in\"/\"out\" from its word times.",
          "⚠ LOOKS AWAY = head turned (reading notes / off camera; may also catch the object held over the face — check frames): never show it — cut it or cover it",
          "with b-roll or a picture. If the same thing is said in several takes, use the LAST take.", ""]
    for name, info in analysis["clips"].items():
        md.append(f"## {name}  ({info['kind']}, {info['dur']:.1f}s, {info['w']}x{info['h']}"
                  f"{', HDR' if info['hdr'] else ''})  thumbs/{name}.jpg")
        away = info.get("away", [])
        if info["kind"] == "talk":
            if away:
                md.append("- looks away at: " + ", ".join(f"{a:.1f}–{b:.1f}" for a, b in away))
            for p in info["phrases"]:
                hit = [f"{max(a, p['in']):.1f}–{min(b, p['out']):.1f}" for a, b in away if a < p["out"] and b > p["in"]]
                md.append(f"- `{p['id']}` {p['in']:.2f}–{p['out']:.2f}  {p['text'] or '(no words)'}"
                          + (f"   ⚠ LOOKS AWAY {', '.join(hit)}" if hit else ""))
                if p["out"] - p["in"] > 5:  # long phrase: word start times (±0.5 s) for sub-trimming
                    md.append(f"  - words: {p['words']}")
        elif info["phrases"] and any(p["text"] for p in info["phrases"]):
            md.append("- (b-roll; stray audio: " + " / ".join(p["text"] for p in info["phrases"] if p["text"]) + ")")
        md.append("")
    open(os.path.join(work, "transcript.md"), "w").write("\n".join(md))


PROGRESS = "--progress" in sys.argv


def progress(k, n, text):
    if PROGRESS: print(f"PROGRESS {k}/{n} {text}", flush=True)


def voiced(regs):
    return [[round(a, 2), round(b, 2)] for a, b in regs]


if "--voiced-only" in sys.argv:
    analysis = json.load(open(os.path.join(work, "analysis.json")))
    n = len(analysis["clips"])
    for k, (name, info) in enumerate(analysis["clips"].items(), 1):
        progress(k, n, name)
        info["voiced"] = []
        if info["audio"]:
            wav = os.path.join(work, "audio", name + ".wav")
            if not os.path.exists(wav):
                extract_wav(os.path.join(src_dir, info["file"]), wav)
            info["voiced"] = voiced(voiced_regions(*envelope(wav)))
        print(f"{name}: {len(info['voiced'])} voiced regions")
    progress(n, n, "done")
    json.dump(analysis, open(os.path.join(work, "analysis.json"), "w"), indent=1)
    sys.exit(0)

if "--gaze-only" in sys.argv:
    analysis = json.load(open(os.path.join(work, "analysis.json")))
    n = len(analysis["clips"])
    for k, (name, info) in enumerate(analysis["clips"].items(), 1):
        progress(k, n, name)
        if info["kind"] == "talk":
            info["away"] = away_spans(os.path.join(src_dir, info["file"]), info["hdr"])
            print(f"{name}: looks away {len(info['away'])}x")
    progress(n, n, "done")
    json.dump(analysis, open(os.path.join(work, "analysis.json"), "w"), indent=1)
    write_md(analysis)
    sys.exit(0)

clips = sorted(f for f in os.listdir(src_dir) if f.lower().endswith(VIDEO_EXT))
analysis = {"episode": episode, "src_dir": os.path.relpath(src_dir, ROOT), "clips": {}}

for ci, f in enumerate(clips, 1):
    path = os.path.join(src_dir, f); name = os.path.splitext(f)[0]
    progress(ci, len(clips), name)
    info = probe(path)
    info["file"] = f
    info["wb"] = auto_wb(path, info)
    words, phrases, regs = [], [], []
    if info["audio"]:
        wav = os.path.join(work, "audio", name + ".wav")
        extract_wav(path, wav)
        base = os.path.join(work, "audio", name)
        run(["whisper-cli", "-m", MODEL, "-f", wav, "-ml", "1", "-sow", "-oj", "-of", base, "-np",
             "-dtw", "small.en"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for s in json.load(open(base + ".json"))["transcription"]:
            t = s["text"].strip()
            if t and re.search(r"\w", t):
                words.append([s["offsets"]["from"] / 1000, s["offsets"]["to"] / 1000, t])
        env, step = envelope(wav)
        regs = voiced_regions(env, step)
        # whisper word times drift, so give every word to the voiced region nearest its midpoint
        owner = {}
        for wi, w in enumerate(words):
            mid = (w[0] + w[1]) / 2
            if regs:
                owner[wi] = min(range(len(regs)), key=lambda r: 0 if regs[r][0] <= mid <= regs[r][1]
                                else min(abs(mid - regs[r][0]), abs(mid - regs[r][1])))
        for k, (a, b) in enumerate(regs, 1):
            ws = [words[wi] for wi in sorted(owner) if owner[wi] == k - 1]
            # pad edges so consonants aren't clipped
            phrases.append({"id": f"P{ci}-{k}", "in": round(max(0, a - 0.06), 2),
                            "out": round(min(info["dur"], b + 0.10), 2),
                            "text": " ".join(w[2] for w in ws),
                            "words": " ".join(f"{w[2]}@{w[0]:.1f}" for w in ws)})
    spoken = sum(p["out"] - p["in"] for p in phrases if p["text"])
    info["kind"] = "talk" if len(words) >= 6 and spoken >= 2.0 else "broll"
    info["words"] = words; info["phrases"] = phrases; info["voiced"] = voiced(regs)
    info["away"] = away_spans(path, info["hdr"]) if info["kind"] == "talk" else []
    analysis["clips"][name] = info

    # contact sheet: 4 frames
    g = grade_filter(info["hdr"], *info["wb"])
    n = 4; interval = max(info["dur"] / n, 0.05)
    run([FF, "-v", "error", "-y", "-i", path, "-filter_complex",
         f"[0:v]fps=1/{interval:.3f},{g},scale=270:-2,tile={n}x1:padding=6[v]", "-map", "[v]",
         "-frames:v", "1", os.path.join(work, "thumbs", name + ".jpg")])
    print(f"{name}: {info['kind']} {info['dur']:.1f}s, {len(phrases)} phrases, "
          f"looks away {len(info['away'])}x")

progress(len(clips), len(clips), "done")
json.dump(analysis, open(os.path.join(work, "analysis.json"), "w"), indent=1)
write_md(analysis)
print("wrote", os.path.relpath(work, ROOT))
