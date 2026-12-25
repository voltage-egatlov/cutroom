"""Pick the episode's accent colour from the object itself.

Usage: accent.py <image or video> [time]   -> prints a hex colour like #6E2A33

Finds the object's dominant saturated hue (ignoring walls, skin-neutral greys) and
turns it into a quiet, deep version of itself (low lightness, muted saturation), so
every episode gets its own colour but they all feel like one series.
"""
import colorsys
import subprocess
import sys

from common import FF

# the "suave" target: deep and muted, same for every episode, only the hue changes
LIGHT, SAT = 0.26, 0.50  # a touch deeper: reads better on warm, busy walls
SIZE = 96


def pixels(src, t=None):
    cmd = [FF, "-v", "error"] + (["-ss", str(t)] if t is not None else []) + [
        "-i", src, "-frames:v", "1", "-vf", f"scale={SIZE}:{SIZE * 16 // 9}", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"]
    raw = subprocess.check_output(cmd)
    return [tuple(raw[i:i + 3]) for i in range(0, len(raw), 3)]


def accent(src, t=None):
    bins = [0.0] * 36  # 10-degree hue buckets, weighted by how colourful each pixel is
    for r, g, b in pixels(src, t):
        h, l, s = colorsys.rgb_to_hls(r / 255, g / 255, b / 255)
        if s < 0.35 or l < 0.12 or l > 0.85:
            continue  # greys, shadows, highlights
        bins[int(h * 36) % 36] += s * (1 - abs(l - 0.5))
    if not any(bins):
        return "#3A3A3A"
    k = max(range(36), key=lambda i: bins[i] + 0.5 * (bins[i - 1] + bins[(i + 1) % 36]))
    r, g, b = colorsys.hls_to_rgb((k + 0.5) / 36, LIGHT, SAT)
    return "#%02X%02X%02X" % (round(r * 255), round(g * 255), round(b * 255))


def ass_colour(hexc, alpha="00"):
    """#RRGGBB -> ASS &HAABBGGRR"""
    return f"&H{alpha}{hexc[5:7]}{hexc[3:5]}{hexc[1:3]}"


if __name__ == "__main__":
    print(accent(sys.argv[1], float(sys.argv[2]) if len(sys.argv) > 2 else None))
