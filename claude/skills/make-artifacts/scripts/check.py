"""Find what would look broken: overflow, collisions, bad page references."""
from __future__ import annotations

import re

from kit import BOTTOM, H, L, R, TOP, W

EPS = 1.5
GAP = 30                     # more empty room than this below the content looks unfinished


def hit(a, b, eps=EPS):
    return (min(a[0] + a[2], b[0] + b[2]) - max(a[0], b[0]) > eps
            and min(a[1] + a[3], b[1] + b[3]) - max(a[1], b[1]) > eps)


def inside(a, b):
    return (a[0] >= b[0] - EPS and a[1] >= b[1] - EPS
            and a[0] + a[2] <= b[0] + b[2] + EPS and a[1] + a[3] <= b[1] + b[3] + EPS)


def segments(line):
    for (x1, y1), (x2, y2) in zip(line.points, line.points[1:]):
        yield (min(x1, x2) - 1, min(y1, y2) - 1, abs(x1 - x2) + 2, abs(y1 - y2) + 2)


def backed(items, i, j, ink):
    """Is there a filled box between item j and text i that carries the ink?"""
    return any(b.filled and j < n < i and inside(ink, b.rect) for n, b in enumerate(items))


def crossed(items, i, t, j, line):
    """Does the line run through the text, with no filled box between them?"""
    return any(hit(k, g, 1) and not backed(items, i, j, k) for k in t.ink for g in segments(line))


def cut(items, i, t, j, shape):
    """Does an edge of an earlier shape run through the text?"""
    return any(hit(k, shape.rect) and not inside(k, shape.rect) and not backed(items, i, j, k)
               for k in t.ink)


def through(line, r):
    """Does a segment enter the rect on one side and leave on the other?"""
    for (x1, y1), (x2, y2) in zip(line.points, line.points[1:]):
        lo, hi, across, a, b, c, d = (
            (min(x1, x2), max(x1, x2), y1, r[0], r[0] + r[2], r[1], r[1] + r[3]) if y1 == y2 else
            (min(y1, y2), max(y1, y2), x1, r[1], r[1] + r[3], r[0], r[0] + r[2]))
        if lo < a - EPS and hi > b + EPS and c + EPS < across < d - EPS:
            return True
    return False


def within(point, r):
    return r[0] + EPS < point[0] < r[0] + r[2] - EPS and r[1] + EPS < point[1] < r[1] + r[3] - EPS


def crosses(a, b):
    """Do two lines cross, away from where either one starts or ends?"""
    ends = [p for ln in (a, b) for p in (ln.points[0], ln.points[-1])]
    return any(hit(g, h, 1) and not any(hit(g, near) and hit(h, near) for near in
                                        ((x - 4, y - 4, 8, 8) for x, y in ends))
               for g in segments(a) for h in segments(b))


def unreadable(items, i, t, dark_page):
    """Is the text the wrong tone for the fill right behind it, or for the page itself?"""
    if t.dark is None:
        return False
    behind = [s for s in items[:i] if s.dark is not None and s.kind == "shape"
              and any(hit(k, s.rect) for k in t.ink)]
    return t.dark != (behind[-1].dark if behind else dark_page)


def check_line(items, i, line):
    out = []
    if not inside(line.rect, (0, 0, W, H)):
        out.append(("NG", f"{line.name}がページの外に出る: {line.points}"))
    for j, s in enumerate(items):
        if s.kind not in ("shape", "image"):
            continue
        ends = [line.points[0], line.points[-1]]
        if j > i and any(within(p, s.rect) for p in ends):
            out.append(("NG", f"{line.name}の端が図形に隠れる: {s.name}"))
        elif s.kind == "image" and (through(line, s.rect) or any(within(p, s.rect) for p in ends)):
            out.append(("NG", f"{line.name}がアイコンを貫く: {s.name}"))
        elif j < i and through(line, s.rect):
            out.append(("注意", f"{line.name}が箱を素通りする: {s.name}"))
    return out


def marks(t):
    """The rects an item really fills."""
    return t.ink if t.kind == "text" else [t.rect]


def check_gap(page):
    """Does the content end far above the note, or above the foot of a page without one?"""
    ends = [y + h for t in page.items[page.fixed:] for _, y, _, h in marks(t)]
    if page.kind not in ("page", "highlight") or not ends:
        return []
    gap = page.floor - max(ends)
    return [("注意", f"下が大きく空く（あと {gap:.0f}。y = {page.floor:.0f} まで広げる）")] if gap > GAP else []


def check_numbers(page):
    """Do the circled numbers and the numbers that open a pill run 1, 2, 3 with none left out?"""
    found = {int(m[1]) for t in page.items[page.fixed:] if t.kind == "text"
             for m in [re.fullmatch(r"番号 (\d+)", t.name)] if m} | set(page.pill_numbers)
    missing = sorted(set(range(1, max(found, default=0) + 1)) - found)
    return [("注意", f"番号が 1 から続いていない（無い番号: {'、'.join(map(str, missing))}）")] if missing else []


def check_margin(page):
    """Parts added by the author should keep to the content area."""
    out = []
    for t in page.items[page.fixed:]:
        for x, y, w, h in marks(t):
            if x < L - EPS or x + w > R + EPS or y < TOP or y + h > BOTTOM + EPS:
                out.append(("注意", f"中身を置く範囲（x {L}〜{R}、y {TOP}〜{BOTTOM}）から出る: {t.name}"))
                break
    return out


def check_page(page, total):
    """Returns [(level, message)]; level is 'NG' or '注意'."""
    out, items, sheet = check_margin(page) + check_gap(page) + check_numbers(page), page.items, (0, 0, W, H)
    for i, t in enumerate(items):
        if t.kind == "line":
            out += check_line(items, i, t)
            for s in items[i + 1:]:
                if s.kind == "line" and crosses(t, s):
                    pair = "矢印どうし" if t.name == s.name else f"{t.name}と{s.name}"
                    out.append(("注意", f"{pair}が交わる: {t.points} / {s.points}"))
        if t.kind != "text":
            continue
        if t.overflow:
            out.append(("NG", f"文字が枠からはみ出す: {t.name}"))
        if t.widow:
            out.append(("注意", f"最後の行が 1〜2 文字だけになる: {t.name}"))
        if i >= page.fixed and unreadable(items, i, t, page.kind == "cover"):
            out.append(("NG", f"文字の色が背景に埋もれる: {t.name}"))
        if t.size < 12:
            out.append(("NG", f"文字が 12pt より小さい: {t.name}"))
        if any(not inside(k, sheet) for k in t.ink):
            out.append(("NG", f"文字がページの外に出る: {t.name}"))
        for j, s in enumerate(items):
            if s.kind == "text":
                if j > i and any(hit(a, b) for a in t.ink for b in s.ink):
                    out.append(("NG", f"文字どうしが重なる: {t.name} / {s.name}"))
            elif s.kind == "line":
                if crossed(items, i, t, j, s):
                    out.append(("NG", f"{s.name}が文字を横切る: {t.name}"))
            elif j > i and any(hit(k, s.rect) for k in t.ink):
                out.append(("NG", f"文字が上の図形に隠れる: {t.name} / {s.name}"))
            elif j < i and not t.overflow and cut(items, i, t, j, s):
                out.append(("NG", f"{s.name}の枠が文字を横切る: {t.name}"))
    solid = [s for s in items if s.kind in ("shape", "image")]
    for n, a in enumerate(solid):
        if not inside(a.rect, sheet):
            out.append(("NG", f"図形がページの外に出る: {a.name}"))
        for b in solid[n + 1:]:
            numbered = a.name.startswith("番号") or b.name.startswith("番号")
            nested = inside(b.rect, a.rect) and not inside(a.rect, b.rect) and a.kind != "image"
            if hit(a.rect, b.rect) and not nested and not numbered:
                out.append(("NG", f"図形どうしが重なる: {a.name} / {b.name}"))
    for text in page.texts:
        for n in re.findall(r"(?<![0-9A-Za-z])p\.(\d+)", text):
            if not 1 <= int(n) <= total:
                out.append(("NG", f"無いページを指している: p.{n}"))
    return out


def check(deck):
    return [(p.no, lv, m) for p in deck.pages for lv, m in check_page(p, len(deck.pages))]
