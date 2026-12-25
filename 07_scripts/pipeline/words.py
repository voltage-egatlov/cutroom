#!/usr/bin/env python3
"""Precise word times for one window of a clip (whisper is far more accurate on a short window).

Usage: python3 07_scripts/pipeline/words.py 02_work/<episode> <clip> <start> <end>
Prints each word with ABSOLUTE start/end seconds in the source clip, plus pause markers (from audio volume).
"""
import json, os, re, subprocess, sys, tempfile
from common import *

work, clip, a, b = sys.argv[1], sys.argv[2], float(sys.argv[3]), float(sys.argv[4])
A = json.load(open(os.path.join(work, "analysis.json")))
src = os.path.join(ROOT, A["src_dir"], A["clips"][clip]["file"])
with tempfile.TemporaryDirectory() as td:
    wav = os.path.join(td, "w.wav")
    run([FF, "-v", "error", "-y", "-ss", f"{a}", "-t", f"{b - a}", "-i", src, "-ac", "1", "-ar", "16000", wav])
    run(["whisper-cli", "-m", MODEL, "-f", wav, "-ml", "1", "-sow", "-oj", "-of", os.path.join(td, "w"), "-np",
         "-dtw", "small.en"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    words = [(s["offsets"]["from"] / 1000 + a, s["offsets"]["to"] / 1000 + a, s["text"].strip())
             for s in json.load(open(os.path.join(td, "w.json")))["transcription"] if re.search(r"\w", s["text"])]
    env, step = envelope(wav)
    regs = [(x + a, y + a) for x, y in voiced_regions(env, step, min_gap=0.15, min_len=0.05)]
print("voiced:", "  ".join(f"{x:.2f}-{y:.2f}" for x, y in regs))
for s, e, t in words:
    print(f"{s:7.2f} {e:7.2f}  {t}")
