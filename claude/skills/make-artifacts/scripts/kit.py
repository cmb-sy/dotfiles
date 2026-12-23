"""Slide parts for make-artifacts. Units are points on a 960x540 page.

Every part becomes ordinary HTML for the Slides artifact type (1920x1080 px, so
one point is two pixels), and stays editable there. Each part also records
where its ink lands; check.py reads those records.
"""
from __future__ import annotations

import html
import re
from dataclasses import dataclass, field

import icons
from measure import wrap

W, H = 960, 540
L, R = 60, 900            # left and right edge of the content
LEAD = 1.35               # line height as a multiple of the font size

# Colour names are the variables in deck.css.
MAIN, DEEP, WHITE, TEXT, MUTE = "main", "deep", "white", "text", "mute"
COLORS = (MAIN, DEEP, WHITE, TEXT, MUTE, "red", "faint")

STYLES = ("card", "soft", "solid", "deep", "plain", "mute", "warn", "stop", "later", "none")
ALIGN = ("left", "center", "right")
ANCHOR = ("top", "middle")


def px(pt):
    return f"{round(pt * 2, 1):g}px"


@dataclass
class Item:
    kind: str                       # text / shape / line / image
    rect: tuple                     # x, y, w, h
    name: str = ""
    filled: bool = False
    ink: list = field(default_factory=list)      # one rect per text line
    overflow: bool = False
    widow: bool = False
    points: list = field(default_factory=list)   # for lines
    size: float = 0
    dark: bool | None = None        # shape: a dark fill; text: made for a dark fill


def spans(line, bold):
    """Split '**bold** rest' into (text, bold) runs. 2**10 is left as it is."""
    parts = re.split(r"(?<![0-9A-Za-z])\*\*(.+?)\*\*(?![0-9A-Za-z])", line)
    out = [(part, bold or i % 2 == 1) for i, part in enumerate(parts) if part]
    return out or [("", bold)]


class Page:
    def __init__(self, deck, no, kind, sid):
        self.deck, self.no, self.kind, self.sid = deck, no, kind, sid
        self.items: list[Item] = []
        self.html: list[str] = []
        self.texts: list[str] = []
        self.title_text = ""
        self.fixed = 0              # items below this index belong to the page type

    # ---- primitives -------------------------------------------------------

    def _refs(self, s):
        s = "" if s is None else str(s).replace("\r\n", "\n").replace("\t", " ")
        if re.search(r"[\x00-\x09\x0b-\x1f]", s):
            raise ValueError(f"p.{self.no}: 制御文字が入っている: {s!r}")
        return self.deck._resolve(s)

    def height(self, text, size, w, bold=False):
        """Height of the text once wrapped to width w."""
        return sum(len(wrap(spans(ln, bold), size, w))
                   for ln in self._refs(text).split("\n")) * size * LEAD

    def _inline(self, text):
        """Text with **bold** and line breaks, as HTML."""
        text = self._refs(str(text))
        self.texts.append(text)
        return "<br>".join("".join(f"<b>{html.escape(t, False)}</b>" if b else html.escape(t, False)
                                   for t, b in spans(ln, False)) for ln in text.split("\n"))

    def _ink(self, paras, x, y, w, h, align, anchor, pad, name):
        """paras: list of (text, size, bold). Returns the record of where the text lands."""
        if align not in ALIGN or anchor not in ANCHOR:
            raise ValueError(f"p.{self.no}: align は {', '.join(ALIGN)}、anchor は {', '.join(ANCHOR)}: "
                             f"{align} / {anchor}")
        if w <= 0 or h <= 0:
            raise ValueError(f"p.{self.no}: 幅と高さは正の数にする: {w} x {h}")
        lines = [(lw, size, n, last) for text, size, bold in paras for raw in self._refs(text).split("\n")
                 for lw, n, last in wrap(spans(raw, bold), size, w - 2 * pad)]
        total = sum(size * LEAD for _, size, _, _ in lines)
        ty = y + pad if anchor == "top" else y + (h - total) / 2
        ink = []
        for lw, size, _, _ in lines:
            lh = size * LEAD
            lx = {"left": x + pad, "center": x + (w - lw) / 2, "right": x + w - pad - lw}[align]
            ink.append((lx, ty + (lh - size) / 2, lw, size))
            ty += lh
        limit = h - (pad if anchor == "top" else 0)
        too_wide = max(lw for lw, *_ in lines) > w - 2 * pad + 0.5
        return Item("text", (x, y, w, h), name, ink=[i for i in ink if i[2] > 0],
                    overflow=total > limit + 1 or too_wide,
                    widow=any(last and n <= 2 for _, _, n, last in lines),
                    size=min(s for _, s, _, _ in lines))

    @staticmethod
    def _at(x, y, w, h):
        return f"left:{px(x)}; top:{px(y)}; width:{px(w)}; height:{px(h)}"

    def text(self, x, y, w, h, text, size=12, bold=False, color=TEXT, align="left",
             anchor="top", tag="p"):
        """Free text with no box."""
        if color not in COLORS:
            raise ValueError(f"p.{self.no}: color は {', '.join(COLORS)} のどれかにする: {color}")
        self.items.append(self._ink([(text, size, bold)], x, y, w, h, align, anchor, 0, str(text)[:20]))
        self.items[-1].dark = color in (WHITE, "faint")
        look = f"; font-size:{px(size)}; color:var(--{color})" + ("; font-weight:700" if bold else "")
        look += f"; text-align:{align}" if align != "left" else ""
        look += "; align-content:center" if anchor == "middle" else ""
        self.html.append(f'<{tag} style="{self._at(x, y, w, h)}{look}">{self._inline(text)}</{tag}>')

    def box(self, x, y, w, h, title="", body="", style="card", align="left", anchor=None,
            size=13, body_size=12, pad=9):
        """A rectangle with an optional bold title and a body."""
        if style not in STYLES:
            raise ValueError(f"p.{self.no}: style は {', '.join(STYLES)} のどれかにする: {style}")
        anchor = anchor or ("middle" if align == "center" else "top")
        name = str(title or body)[:20]
        paras = [p for p in ((title, size, True), (body, body_size, False)) if p[0]]
        rec = self._ink(paras or [("", 12, False)], x, y, w, h, align, anchor, pad, name)
        self.items.append(Item("shape", (x, y, w, h), name or "箱", filled=True, dark=style in ("solid", "deep")))
        if paras:
            self.items.append(rec)
        look = f"; padding:{px(pad) if anchor == 'top' else 0} {px(pad)}"
        cls = f"b {style}" + (" mid" if anchor == "middle" else "") + (" cen" if align == "center" else "")
        inner = "".join(f'<{t} style="font-size:{px(s)}">{self._inline(v)}</{t}>'
                        for t, v, s in (("h3", title, size), ("p", body, body_size)) if v)
        self.html.append(f'<div class="{cls}" style="{self._at(x, y, w, h)}{look}">{inner}</div>')

    def frame(self, x, y, w, h, label="", style="plain"):
        """An enclosure. Draw it before the things it holds. Label sits top left."""
        self.box(x, y, w, h, title=label, style=style, size=12, pad=7)

    def pill(self, x, y, w, h, text, style="solid", size=12):
        """A small filled label. May sit on top of an arrow."""
        self.box(x, y, w, h, title=text, style=style, align="center", size=size, pad=3)

    def tag(self, cx, y, text, style="warn", size=12):
        """A label as wide as its text, centred on cx. Returns its bottom."""
        w = max(lw for lw, *_ in wrap(spans(self._refs(text), True), size, 9999)) + 16
        self.pill(cx - w / 2, y, w, size * 1.8, text, style, size)
        return y + size * 1.8

    def icon(self, name, x, y, size=36, label=""):
        self.html.append(icons.svg(name, f"left:{px(x)}; top:{px(y)}", round(size * 2),
                                   f"{self.sid}-{len(self.items)}", self._refs(label) or name))
        self.items.append(Item("image", (x, y, size, size), name, filled=True))

    def node(self, cx, cy, icon, name="", sub="", size=36, tag="", w=110):
        """An icon centred on (cx, cy) with its name below. Returns the bottom."""
        self.icon(icon, cx - size / 2, cy - size / 2, size, name)
        y = cy + size / 2 + 3
        for text, bold, colour in ((name, True, DEEP), (sub, False, TEXT)):
            if text:
                h = self.height(text, 12, w, bold)
                self.text(cx - w / 2, y, w, h, text, 12, bold, colour, "center")
                y += h
        return self.tag(cx, y + 3, tag) if tag else y

    def arrow(self, *points, dash=False, color=MAIN, both=False, head=True):
        """A line through the points with a head at the end. Right angles only."""
        if len(points) < 2:
            raise ValueError(f"p.{self.no}: arrow には点が 2 つ以上要る")
        if color not in COLORS:
            raise ValueError(f"p.{self.no}: color は {', '.join(COLORS)} のどれかにする: {color}")
        for a, b in zip(points, points[1:]):
            if a == b:
                raise ValueError(f"p.{self.no}: 長さの無い矢印: {a}")
            if a[0] != b[0] and a[1] != b[1]:
                raise ValueError(f"p.{self.no}: 矢印は水平か垂直だけにする: {a} → {b}")
        n = len(points) - 1
        (ax, ay), (bx, by) = points[-2:]
        if head and abs(ax - bx) + abs(ay - by) < 8:
            raise ValueError(f"p.{self.no}: 矢印の最後の線が短すぎる（8 以上にする）: {points}")
        look = f"color:var(--{color}); border-width:3px" + ("; border-style:dashed" if dash else "")
        for i, (a, b) in enumerate(zip(points, points[1:])):
            start, end = both and i == 0, head and i == n - 1
            kind = "both" if start and end else "end" if end else "none"
            first = ' head-start="filled"' if start and not end else ""
            at = " ".join(f'{k}="{round(v * 2, 1):g}"' for k, v in zip(("x1", "y1", "x2", "y2"), (*a, *b)))
            self.html.append(f'<x-connector {at} head="{kind}"{first} style="{look}"></x-connector>')
        self._record_line(points, "矢印")

    def _record_line(self, points, name):
        xs, ys = [p[0] for p in points], [p[1] for p in points]
        self.items.append(Item("line", (min(xs), min(ys), max(xs) - min(xs), max(ys) - min(ys)),
                               name, points=list(points)))

    def num(self, cx, cy, n, size=20):
        """A numbered circle. May sit on top of an arrow."""
        x, y, name = cx - size / 2, cy - size / 2, f"番号 {n}"
        self.items.append(Item("shape", (x, y, size, size), name, filled=True))
        self.items.append(self._ink([(str(n), 12, True)], x, y, size, size, "center", "middle", 0, name))
        self.html.append(f'<p class="num" style="{self._at(x, y, size, size)}">{self._inline(n)}</p>')

    # ---- composed parts ---------------------------------------------------

    def heading(self, x, y, text, w=400):
        """A bold line above a group. Returns where the group starts."""
        self.text(x, y, w, 13 * LEAD, text, 13, True, DEEP)
        return y + 13 * LEAD + 5

    def steps(self, x, y, w, texts, gap=12, start=1):
        """Numbered explanations, top to bottom. Returns the bottom."""
        for i, t in enumerate(texts, start):
            h = self.height(t, 12, w - 28)
            self.num(x + 10, y + 10, i)
            self.text(x + 28, y + 2, w - 28, h, t)
            y += max(20, h + 2) + gap
        return y - gap

    def table(self, x, y, widths, header, rows, hl=(), bad=(), size=12, bold_first=True):
        """A native table. hl / bad: columns to tint green / red. Returns the bottom."""
        grid = [header, *rows]
        if any(len(r) != len(widths) for r in grid):
            raise ValueError(f"p.{self.no}: 表の列の数がそろっていない")
        pad = 8

        def bold(ri, ci):
            return ri == 0 or (bold_first and ci == 0)
        heights = [max(self.height(c or " ", size, widths[ci] - 2 * pad, bold(ri, ci))
                       for ci, c in enumerate(row)) + 12 for ri, row in enumerate(grid)]
        cells = []
        for ri, row in enumerate(grid):
            cx = x
            for ci, cell in enumerate(row):
                rect, name = (cx, y, widths[ci], heights[ri]), f"表 {ri + 1} 行 {ci + 1} 列"
                self.items.append(Item("shape", rect, name, filled=True))
                self.items.append(self._ink([(cell, size, bold(ri, ci))], *rect, "left", "middle", pad, name))
                kind = "head" if ri == 0 else "hl" if ci in hl else "bad" if ci in bad else ""
                cells.append((ri, ci, cell, kind, bold(ri, ci)))
                cx += widths[ci]
            y += heights[ri]
        self.html.append(self._table_html(x, y - sum(heights), widths, size, cells))
        return y

    def _table_html(self, x, y, widths, size, cells):
        rows = {}
        for ri, ci, cell, kind, bold in cells:
            tag = "th" if ri == 0 else "td"
            w = f' style="width:{widths[ci] / sum(widths):.2%}"' if ri == 0 else ""
            k = f' class="{kind or "first"}"' if kind or (bold and ri) else ""
            text = self._inline(cell)
            rows.setdefault(ri, []).append(f"<{tag}{k}{w}>{'<b>' + text + '</b>' if bold and ri else text}</{tag}>")
        body = "\n".join("<tr>" + "".join(r) + "</tr>" for r in rows.values())
        return (f'<table style="left:{px(x)}; top:{px(y)}; width:{px(sum(widths))}; '
                f'font-size:{px(size)}">\n{body}\n</table>')

    def cards(self, x, y, w, h, items, gap=12, style="card"):
        """Equal boxes side by side. items: (title, body) or (title, body, style)."""
        if not items:
            raise ValueError(f"p.{self.no}: 並べるものが無い")
        cw = (w - gap * (len(items) - 1)) / len(items)
        for i, it in enumerate(items):
            self.box(x + i * (cw + gap), y, cw, h, it[0], it[1], it[2] if len(it) > 2 else style)
        return y + h

    def strip(self, y, head, items, x=L, w=R - L, h=28):
        """One filled word, then the things it covers, in a row."""
        if not items:
            raise ValueError(f"p.{self.no}: 並べるものが無い")
        gap, hw = 9, 60
        self.pill(x, y, hw, h, head)
        cw = (w - hw - gap * len(items)) / len(items)
        for i, t in enumerate(items):
            self.box(x + hw + gap + i * (cw + gap), y, cw, h, t, anchor="middle", size=12)
        return y + h

    def flow(self, x, y, w, h, items, gap=22):
        """Boxes joined by arrows, left to right. Same items as cards()."""
        self.cards(x, y, w, h, items, gap)
        cw = (w - gap * (len(items) - 1)) / len(items)
        for i in range(1, len(items)):
            ax = x + i * (cw + gap)
            self.arrow((ax - gap, y + h / 2), (ax, y + h / 2))
        return y + h

    def phase(self, y, h, head, sub, title, lead, items, style="solid", x=L, w=R - L):
        """A period on the left and the flow that happens in it on the right."""
        self.box(x, y, w, h, style="soft" if style == "solid" else "plain")
        self.box(x, y, 110, h, head, sub, style, "center", size=20, pad=4)
        self.text(x + 125, y + 8, w - 140, 18, title, 13, True, DEEP)
        self.text(x + 125, y + 26, w - 140, 17, lead)
        return self.flow(x + 125, y + 50, w - 140, h - 64, items) + 14

    def bar(self, y, text, style="soft", x=L, w=R - L, h=28):
        """One line that closes the page."""
        self.box(x, y, w, h, body=text, style=style, anchor="middle")
        return y + h

    def asks(self, y, items, choices="承認 ／ 修正 ／ 保留", x=L, w=R - L, gap=8, h=0):
        """Numbered decisions with a blank for the answer. items: (what, why). h: least height."""
        least = h
        cw = 150 if choices else 0
        tw = w - 72 - (cw + 24 if choices else 0)
        for i, (what, why) in enumerate(items, 1):
            h1, h2 = self.height(what, 14, tw, True), self.height(why, 12, tw)
            h = max(least, h1 + h2 + 16)
            ty = y + (h - h1 - h2) / 2
            self.box(x, y, w, h)
            self.pill(x + 14, y + h / 2 - 15, 30, 30, str(i), size=14)
            self.text(x + 58, ty, tw, h1, what, 14, True, DEEP)
            self.text(x + 58, ty + h1, tw, h2, why)
            if choices:
                self.box(x + w - cw - 12, y + h / 2 - 15, cw, 30, body=choices, style="none",
                         align="center", pad=3)
            y += h + gap
        return y - gap


class Deck:
    def __init__(self, refs=None):
        self.pages: list[Page] = []
        self.keys: dict[str, int] = {}
        self.known = refs           # None on the first pass, which only collects keys
        self.chapters: list[str] = []
        self.label = ""

    def _resolve(self, s):
        """[[key]] becomes p.4, [[a..b]] becomes p.4–7."""
        def one(key):
            if self.known is None:
                return 0
            if key not in self.known:
                raise ValueError(f"[[{key}]] に当たるページが無い。key= を付けたのは: "
                                 f"{', '.join(self.known) or 'なし'}")
            return self.known[key]

        def sub(m):
            a, _, b = m.group(1).partition("..")
            pa = one(a.strip())
            pb = one(b.strip()) if b else pa
            if pb < pa:
                raise ValueError(f"[[{m.group(1)}]] の前後が逆: p.{pa} と p.{pb}")
            return f"p.{pa}" if pb == pa else f"p.{pa}–{pb}"
        return re.sub(r"\[\[([^\]]+)\]\]", sub, s)

    def _new(self, kind, key):
        no = len(self.pages) + 1
        if key:
            if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]{0,40}", key):
                raise ValueError(f"key は英字で始まる英数字にする: {key}")
            if re.fullmatch(r"page-\d+|cover", key, re.I):
                raise ValueError(f"key に page-番号 と cover は使えない: {key}")
            # Each key is a file name, and the disk may ignore case.
            if key.lower() in (k.lower() for k in self.keys):
                raise ValueError(f"key が重なっている（大文字と小文字は区別しない）: {key}")
            self.keys[key] = no
        page = Page(self, no, kind, key or ("cover" if kind == "cover" else f"page-{no}"))
        self.pages.append(page)
        return page

    @staticmethod
    def _title(page, x, y, w, h, text, size, colour, tag="h2"):
        page.title_text = page._refs(text)
        page.text(x, y, w, h, text, size, True, colour, anchor="middle", tag=tag)
        page.items[-1].name = "題"

    def _footer(self, page):
        page.items.append(page._ink([(str(page.no), 12, False)], R - 40, 492, 40, 17, "right", "top", 0, "ページ番号"))
        page.html.append(f'<div class="no" style="{page._at(R - 40, 492, 40, 17)}"></div>')
        self._label(page, WHITE if page.kind == "section" else MUTE)
        page.fixed = len(page.items)

    def _label(self, page, colour):
        if self.label:
            page.text(R - 200, 14, 200, 17, self.label, 12, True, colour, "right")

    # ---- page types -------------------------------------------------------

    def cover(self, kicker, title, lead, points="", byline=""):
        if any(q.kind == "cover" for q in self.pages):
            raise ValueError("表紙は 1 枚だけにする")
        p = self._new("cover", None)
        p.html.append(f'<div class="band" style="{p._at(0, 0, W, 320)}"></div>')
        p.text(L, 150, R - L, 20, kicker, 14, True, WHITE)
        self._title(p, L, 176, R - L, 54, title, 36, WHITE, "h1")
        p.text(L, 238, R - L, 46, lead, 16, False, WHITE)
        if points:
            p.text(L, 356, R - L, 46, points, 16, True, DEEP)
        if byline:
            p.text(L, 412, R - L, 17, byline, 12, False, MUTE)
        self._label(p, WHITE)
        p.fixed = len(p.items)
        return p

    def section(self, no, title, lead, cards=(), badge="", key=None):
        """Chapter opener. Set deck.chapters first; no counts from 1."""
        if not 1 <= no <= len(self.chapters):
            raise ValueError(f"章 {no} が deck.chapters に無い")
        p = self._new("section", key)
        p.html.append(f'<div class="band" style="{p._at(0, 0, W, 350)}"></div>')
        gap = 8
        cw = (R - L - gap * (len(self.chapters) - 1)) / len(self.chapters)
        for i, name in enumerate(self.chapters, 1):
            x, on = L + (i - 1) * (cw + gap), i == no
            p.html.append(f'<div class="{"bar on" if on else "bar"}" style="{p._at(x, 36, cw, 3)}"></div>')
            p.text(x + 10, 46, cw - 10, 18, f"{i:02}　{name}", 13, on, WHITE if on else "faint")
        p.text(L, 165, 180, 130, f"{no:02}", 96, True, WHITE)
        if badge:
            p.box(250, 160, 140, 24, badge, align="center", pad=3)
        self._title(p, 250, 190, R - 250, 54, title, 38, WHITE)
        p.text(250, 248, R - 250, 44, lead, 16, False, WHITE)
        if cards:
            p.cards(L, 382, R - L, 90, cards, gap=16)
        self._footer(p)
        return p

    def page(self, eyebrow, title, note="", key=None):
        """A content page. Put parts between y=100 and the note."""
        p = self._new("page", key)
        p.text(L, 36, R - L, 18, eyebrow, 13, True, MAIN)
        self._title(p, L, 56, R - L, 36, title, 24, DEEP)
        if note:
            h = p.height("※ " + note, 12, 740)
            y = 522 - h
            p.html.append(f'<div class="rule" style="{p._at(L, y - 6, 740, 1)}"></div>')
            p._record_line([(L, y - 6), (800, y - 6)], "注釈の線")
            p.text(L, y, 740, h, "※ " + note, 12, False, MUTE)
        self._footer(p)
        return p

    def highlight(self, badge, title, key=None):
        """A tinted page for what the reader must act on."""
        p = self._new("highlight", key)
        p.pill(L, 36, 116, 26, badge, "deep", 13)
        self._title(p, L, 68, R - L, 36, title, 24, DEEP)
        self._footer(p)
        return p
