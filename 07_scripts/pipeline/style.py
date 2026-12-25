"""The look of every video: style/style.json, on top of the defaults below. Taste that isn't a number (story, tone,
what never to do) is in style/rules.md, which Claude reads.

  captions.font       PostScript name of the font (a file in 06_assets/fonts also works)
  captions.size       px at 1080 wide; captions.stretch = [width %, height %]
  captions.words      1 = one word at a time; more = up to that many in one caption
  captions.upper      true = ALL CAPS
  captions.color      "object" = a deep, muted colour picked from the object (an edit list's "accent" wins);
                      "#RRGGBB" = always this one
  captions.outline    outline colour
  captions.plate      "#RRGGBB" = a box behind the words; null = none
  captions.place      "top" = above the head, moving off the subject; "low" = always near the bottom
  captions.light      colour a word flips to over something dark (no flip with a plate)
  pictures.frame      "border" (square white border), "round" (rounded corners), "tilt" (a tilted print), "none"
  pictures.border     border width in px
  zoom                slow push on the talking shot [from, to], alternating at every cut; [[1, 1], [1, 1]] = still
  music, whoosh       default volumes; 0 = off. An edit list's own "music"/"whoosh" wins
  clean_open          QA: nothing may cover the first 2 seconds
  timezone            for posting, e.g. "America/New_York"; null = the Mac's own (used by Cutroom)
  broll_faces         QA: false = warn when a person's face is in b-roll
"""
import json, os

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
# CUTROOM_STYLE: another folder to take the look from (the setup wizard tries a draft that way)
FILE = os.path.join(ROOT, os.environ.get("CUTROOM_STYLE") or "style", "style.json")
DEFAULTS = {
    "name": "Starter",
    "captions": {"font": "Helvetica-Bold", "size": 104, "stretch": [100, 100], "words": 3, "upper": False,
                 "color": "#FFFFFF", "outline": "#1A1A1A", "plate": None, "place": "low", "light": "#F4F1EE"},
    "pictures": {"frame": "border", "border": 4},
    "zoom": [[1.00, 1.035], [1.09, 1.125]],
    "music": 0.13, "whoosh": 0.0,
    "clean_open": False, "broll_faces": True, "timezone": None,
}


def load(path=FILE):
    try: own = json.load(open(path))
    except FileNotFoundError: own = {}
    out = {}
    for k, v in DEFAULTS.items():
        out[k] = {**v, **own.get(k, {})} if isinstance(v, dict) else own.get(k, v)
    return out
