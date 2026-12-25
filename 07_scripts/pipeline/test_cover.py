"""Checks that every rendered episode with a "cover" in its edit list has no caption on screen at that instant.

Run from the project root: python3 -m unittest 07_scripts/pipeline/test_cover.py
"""
import glob, json, os, re, unittest

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def caption_spans(ass_path):
    spans = []
    for line in open(ass_path):
        m = re.match(r"Dialogue: 1,(\d+):(\d+):([\d.]+),(\d+):(\d+):([\d.]+),Word", line)
        if m:
            a = int(m[1]) * 3600 + int(m[2]) * 60 + float(m[3])
            b = int(m[4]) * 3600 + int(m[5]) * 60 + float(m[6])
            spans.append((a, b))
    return spans


class CoverFrameIsCaptionFree(unittest.TestCase):
    def test_cover_instants(self):
        checked = 0
        for edl in glob.glob(os.path.join(ROOT, "02_work", "*", "*.json")):
            try:
                d = json.load(open(edl))
            except (ValueError, UnicodeDecodeError):
                continue
            if not isinstance(d, dict) or "cover" not in d:
                continue
            name = os.path.splitext(os.path.basename(edl))[0]
            ass = os.path.join(os.path.dirname(edl), f"render_{name}", "captions.ass")
            if not os.path.exists(ass):
                continue
            c = d["cover"]
            hits = [(a, b) for a, b in caption_spans(ass) if a <= c < b]
            self.assertEqual(hits, [], f"{edl}: caption on screen at cover {c}s")
            checked += 1
        self.assertGreater(checked, 0, "no rendered episode with a cover found")


if __name__ == "__main__":
    unittest.main()
