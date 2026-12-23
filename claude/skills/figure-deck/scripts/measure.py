"""Text widths in Yu Gothic, taken from the copy PowerPoint carries."""
from __future__ import annotations

import functools
import os
import re
from pathlib import Path

from PIL import ImageFont

FONT_DIR = Path(os.environ.get(
    "FIGURE_DECK_FONTS", "/Applications/Microsoft PowerPoint.app/Contents/Resources/DFonts"))
NO_START = set("、。，．）」』】〉》・ー：；！？ァィゥェォッャュョぁぃぅぇぉっゃゅょ,.)]:;!?%…～〜")
NO_END = set("（「『【〈《([")
SLACK = 1.01        # leave a little room over what the font tables say


@functools.lru_cache
def font(bold):
    path = FONT_DIR / ("YuGothB.ttc" if bold else "YuGothM.ttc")
    if not path.exists():
        raise SystemExit(f"figure-deck: 游ゴシックが見つからない: {path}（FIGURE_DECK_FONTS で場所を渡せる）")
    return ImageFont.truetype(str(path), 200)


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
    lines, cur, chars = [], 0.0, 0
    for t, w in tokens:
        if cur and cur + w > limit and t != " ":
            lines.append((cur, chars))
            cur, chars = 0.0, 0
        if t == " " and not cur:
            continue
        cur, chars = cur + w, chars + len(t)
    lines.append((cur, chars))
    return [(w, n, len(lines) > 1 and i == len(lines) - 1) for i, (w, n) in enumerate(lines)]
