#!/usr/bin/env python3
"""Regression test for qa.py: every mistake the user caught on 2026-12-10 must be flagged, and its fix must pass.
Usage: python3 07_scripts/pipeline/test_qa.py   (~1-2 min; whisper runs on each case)"""
import glob, os, sys, unittest
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qa import check_talk, check_instrument, repeats, ROOT

def clip(ep, n): return glob.glob(os.path.join(ROOT, "01_raw", ep, f"*_{n}_D*"))[0]
BTN, DRY, MC = clip("2026-12-09_push-to-open-button", "0469"), clip("2026-12-08_its-almost-dry", "0483"), clip("2026-12-08_micro-center-drive", "0477")
GERBER, AMP, HELMET = clip("2026-12-08_gerber-clutch", "0472"), clip("2026-12-09_fender-mustang-micro", "0471"), clip("2026-12-09_helmet-racer", "0474")

def has(ws, s): return any(s in w for w in ws)

class CaughtByUser(unittest.TestCase):
    def test_hanging_whether_youre(self):        # "It's for anybody who can't pull open a heavy door, | whether you're…"
        self.assertTrue(has(check_talk(BTN, 154.3, 157.0, 21.6)[0], "ends mid-sentence"))
        self.assertFalse(has(check_talk(BTN, 154.3, 162.0, 21.6)[0], "ends mid-sentence"))

    def test_vietnam_and(self):                   # "…carried their fighting knives in Vietnam as | and they were sold…"
        self.assertTrue(has(check_talk(GERBER, 41.3, 45.8, 15.3)[0], "ends mid-sentence"))

    def test_fragment_start(self):                # "| was about 900 square feet."
        ws = check_talk(MC, 125.85, 127.7, 19.6)[0]
        self.assertTrue(has(ws, "starts mid-sentence") or has(ws, "short fragment"))

    def test_lone_fragment(self):                 # "Just so you remember." on its own
        self.assertTrue(has(check_talk(DRY, 247.75, 248.85, 35.3)[0], "short fragment"))

    def test_end_pause_before_reaching_for_camera(self):   # Helmet Racer question held too long
        self.assertTrue(has(check_talk(HELMET, 119.2, 144.6, 32.9, last=True)[0], "silence after the last word"))

    def test_dead_air_before_many_old_stations(self):      # 1.4 s of nothing before "Many old stations"
        self.assertTrue(has(check_talk(BTN, 263.4, 270.9, 50.3)[0], "silence before the first word"))
        self.assertFalse(has(check_talk(BTN, 264.6, 270.9, 50.3)[0], "silence before the first word"))

    def test_riff_false_start(self):              # Money for Nothing: a note, a gap, the real start at 14.68
        for a in (13.25, 13.75):
            self.assertTrue(has(check_instrument(AMP, a, 21.95, 2.45, 0.3), "false start"), a)
        self.assertFalse(has(check_instrument(AMP, 14.62, 21.95, 2.45, 0.3), "false start"))

    def test_same_phrase_twice(self):           # "My friend Josh knew that…" then "…birthday present from my friend Josh."
        story = [(0, 0.0, "It's one of my favorite songs on the album. My friend Josh knew that and so he bought me this."),
                 (1, 14.3, "I got it a couple years ago as a birthday present from my friend Josh.")]
        self.assertTrue(any("my friend josh" in w for w in repeats(story)))
        story[0] = (0, 0.0, "It's one of my favorite songs on the album.")
        self.assertEqual(repeats(story), [])
        self.assertEqual(repeats([(0, 0.0, 'on Pusha T\'s "It\'s Almost Dry."'), (1, 9.0, 'In 2022, "It\'s Almost Dry" came out.')]), [])

if __name__ == "__main__":
    unittest.main(verbosity=2)
