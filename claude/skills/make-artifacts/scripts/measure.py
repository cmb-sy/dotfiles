"""Text widths in Noto Sans JP, the face the slides load from Google Fonts."""
from __future__ import annotations

import functools
import os
import re
import urllib.request
from pathlib import Path

from PIL import ImageFont

CACHE = Path(os.environ.get("MAKE_ARTIFACTS_CACHE", Path.home() / ".cache/make-artifacts"))
SOURCE = "https://raw.githubusercontent.com/google/fonts/main/ofl/notosansjp/NotoSansJP%5Bwght%5D.ttf"
NO_START = set("、。，．）」』】〉》・ー：；！？ァィゥェォッャュョぁぃぅぇぉっゃゅょ,.)]:;!?%…～〜")
NO_END = set("（「『【〈《([")
SLACK = 1.01        # leave a little room over what the font tables say


@functools.lru_cache
def font(bold):
    path = CACHE / "NotoSansJP.ttf"
    if not path.exists():
        CACHE.mkdir(parents=True, exist_ok=True)
        part = path.with_suffix(".part")
        with urllib.request.urlopen(SOURCE, timeout=60) as r:
            part.write_bytes(r.read())
        part.replace(path)
    f = ImageFont.truetype(str(path), 200)
    f.set_variation_by_axes([700 if bold else 400])
    return f


@functools.lru_cache(maxsize=20000)
def width(text, bold):
    return font(bold).getlength(text) / 200 * SLACK


def wrap(runs, size, limit):
    """Break runs into lines. Returns [(width, characters, is_wrapped_last_line)]."""
    tokens = []
    for text, bold in runs:
        for t in re.findall(r"[!-~]+| |[^!-~ ]", text):
            w = width(t, bold) * size
            if tokens and (t[0] in NO_START or tokens[-1][0][-1] in NO_END):
                tokens[-1] = (tokens[-1][0] + t, tokens[-1][1] + w)
            else:
                tokens.append((t, w))
    lines, cur, chars, ink = [], 0.0, 0, 0.0      # ink: the width without the spaces at the end
    for t, w in tokens:
        if cur and cur + w > limit and t != " ":
            lines.append((ink, chars))
            cur, chars = 0.0, 0
        if t == " " and not cur:
            continue
        cur, chars = cur + w, chars + len(t)
        ink = ink if t == " " else cur
    lines.append((ink, chars))
    return [(w, n, len(lines) > 1 and i == len(lines) - 1) for i, (w, n) in enumerate(lines)]
