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
TOP, BOTTOM = 95, 480     # where the content of a page may go
NOTE_GAP = 12             # room between the content and the line above the note
LEAD = 1.35               # line height as a multiple of the font size

# Colour names are the variables in deck.css.
MAIN, DEEP, WHITE, TEXT, MUTE = "main", "deep", "white", "text", "mute"
COLORS = (MAIN, DEEP, WHITE, TEXT, MUTE, "red", "faint")

STYLES = ("card", "soft", "solid", "deep", "plain", "mute", "warn", "stop", "later", "none")
BORDERED = ("plain", "stop", "later", "none")       # with a border of one point in deck.css
ALIGN = ("left", "center", "right")
ANCHOR = ("top", "middle")
BAR_KINDS = ("", "on", "bad")

BAR, ROW = 12, 30         # thickness of a chart bar, and the height of its row
BAR_ROOM = 20             # the longest bar gets at least this
# Sizes from roomy to tight. The tight one is for text that does not fit the roomy one.
CARD_LOOKS = ((14, 13, 12), (13, 12, 9))        # title, body, padding
ASK_LOOKS = ((16, 13, 16), (14, 12, 12))        # what, why, room above and below added up
COVER_TITLES = (52, 48, 44, 40, 36)
PAGE_TITLES = (28, 26, 24)
SECTION_TITLES = (38, 32, 28)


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
        self.pill_numbers: list[int] = []            # from pills such as "3 登録"
        self.floor = BOTTOM         # how far down the content should reach

    # ---- primitives -------------------------------------------------------

    def _refs(self, s):
        s = "" if s is None else str(s).replace("\r\n", "\n").replace("\t", " ")
        if re.search(r"[\x00-\x09\x0b-\x1f]", s):
            raise ValueError(f"p.{self.no}: 制御文字が入っている: {s!r}")
        return self.deck._resolve(s)

    def _lines(self, text, size, w, bold=False):
        """The text wrapped to width w: what wrap() returns, over all its lines."""
        return [found for ln in self._refs(text).split("\n") for found in wrap(spans(ln, bold), size, w)]

    def height(self, text, size, w, bold=False):
        """Height of the text once wrapped to width w."""
        return len(self._lines(text, size, w, bold)) * size * LEAD

    def _fits(self, paras, w, h):
        """Do the paras, (text, size, bold), fit w x h once wrapped?"""
        tall = sum(self.height(text, size, w, bold) for text, size, bold in paras)
        wide = max((lw for text, size, bold in paras for lw, *_ in self._lines(text, size, w, bold)), default=0)
        return tall <= h + 1 and wide <= w + 0.5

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
        inset = max(0, pad - 1) if style in BORDERED else pad       # the border takes its room out of the padding
        look = f"; padding:{px(inset) if anchor == 'top' else 0} {px(inset)}"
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
        if m := re.match(r"(\d{1,2})(?:[.．]?\s+(?!件|社|人|回|日|分|時|年|か月|台|つ|%)\S|$)", str(text)):
            self.pill_numbers.append(int(m[1]))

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

    def heading(self, x, y, text, w=0):
        """A bold line above a group. w=0 runs to the right edge. Returns where the group starts."""
        self.text(x, y, w or R - x, 15 * LEAD, text, 15, True, DEEP)
        return y + 15 * LEAD + 7

    def steps(self, x, y, w, texts, gap=12, start=1):
        """Numbered explanations, top to bottom. Returns the bottom."""
        for i, t in enumerate(texts, start):
            h = self.height(t, 13, w - 28)
            self.num(x + 10, y + 10, i)
            self.text(x + 28, y + 1, w - 28, h, t, 13)
            y += max(20, h + 2) + gap
        return y - gap

    def table(self, x, y, widths, header, rows, hl=(), bad=(), size=12, bold_first=True, num=(), h=0):
        """A native table. hl / bad: columns to tint green / red. num: columns of figures. h: least height.

        Returns the bottom.
        """
        grid = [header, *rows]
        if any(len(r) != len(widths) for r in grid):
            raise ValueError(f"p.{self.no}: 表の列の数がそろっていない")
        absent = [c for c in (*hl, *bad, *num) if c not in range(len(widths))]
        if absent:
            raise ValueError(f"p.{self.no}: 表に無い列（左端が 0）: {', '.join(map(str, absent))}")
        pad = 8

        def bold(ri, ci):
            return ri == 0 or (bold_first and ci == 0) or (ci in num and ci in hl)
        heights = [max(self.height(c or " ", size, widths[ci] - 2 * pad, bold(ri, ci))
                       for ci, c in enumerate(row)) + 12 for ri, row in enumerate(grid)]
        spare = max(0, h - sum(heights)) / len(grid)         # shared out evenly over the rows
        heights = [tall + spare for tall in heights]
        cells = []
        for ri, row in enumerate(grid):
            cx = x
            for ci, cell in enumerate(row):
                rect, name = (cx, y, widths[ci], heights[ri]), f"表 {ri + 1} 行 {ci + 1} 列"
                # A cell without a tint shows what is behind the table.
                tinted = ci in hl or ci in bad
                self.items.append(Item("shape", rect, name, filled=tinted, dark=False if tinted else None))
                align = "right" if ci in num else "left"
                self.items.append(self._ink([(cell, size, bold(ri, ci))], *rect, align, "middle", pad, name))
                self.items[-1].dark = False
                names = (("hl", ci in hl), ("bad", ci in bad and ci not in hl), ("right", ci in num),
                         ("first", ri > 0 and bold_first and ci == 0))
                cells.append((ri, ci, cell, " ".join(n for n, on in names if on), bold(ri, ci)))
                cx += widths[ci]
            y += heights[ri]
        top = y - sum(heights)
        self.html.append(self._table_html(x, top, widths, size, cells, 6 + spare / 2))
        self._rule(x, top - 1, sum(widths), 1.5, "top", "表の上の線")
        return y

    def _table_html(self, x, y, widths, size, cells, air):
        rows = {}
        room = f"padding:{px(air)} 16px" if air > 6 else ""
        for ri, ci, cell, names, bold in cells:
            tag = "th" if ri == 0 else "td"
            look = "; ".join(s for s in (f"width:{widths[ci] / sum(widths):.2%}" if ri == 0 else "", room) if s)
            w = f' style="{look}"' if look else ""
            k = f' class="{names}"' if names else ""
            text = self._inline(cell)
            rows.setdefault(ri, []).append(f"<{tag}{k}{w}>{'<b>' + text + '</b>' if bold and ri else text}</{tag}>")
        body = "\n".join("<tr>" + "".join(r) + "</tr>" for r in rows.values())
        return (f'<table style="left:{px(x)}; top:{px(y)}; width:{px(sum(widths))}; '
                f'font-size:{px(size)}">\n{body}\n</table>')

    def _rule(self, x, y, w, h=1, kind="", name=""):
        """A thin straight line. With a name the check sees it, and reports text it runs through."""
        self.html.append(f'<div class="{f"rule {kind}".strip()}" style="{self._at(x, y, w, h)}"></div>')
        if name:
            cx, cy = x + w / 2, y + h / 2
            self._record_line([(x, cy), (x + w, cy)] if w > h else [(cx, y), (cx, y + h)], name)

    def _entries(self, items, sizes, form):
        """Stop on an empty list, or on an entry that is not a tuple of one of the sizes."""
        if not items:
            raise ValueError(f"p.{self.no}: 並べるものが無い")
        for it in items:
            if not isinstance(it, (tuple, list)) or len(it) not in sizes:
                raise ValueError(f"p.{self.no}: 項目は {form} の形で渡す: {it!r}")

    def cards(self, x, y, w, h, items, gap=12, style="card", anchor="top"):
        """Equal boxes side by side. items: (title, body) or (title, body, style). h=0 fits the text."""
        self._entries(items, (2, 3), "(題, 本文) か (題, 本文, style)")
        cw = (w - gap * (len(items) - 1)) / len(items)
        for size, body_size, pad in CARD_LOOKS:
            texts = [[p for p in ((it[0], size, True), (it[1], body_size, False)) if p[0]] for it in items]
            if all(self._fits(paras, cw - 2 * pad, h - 2 * pad if h else H) for paras in texts):
                break
        h = h or 2 * pad + max(sum(self.height(t, s, cw - 2 * pad, b) for t, s, b in paras) for paras in texts)
        for i, it in enumerate(items):
            self.box(x + i * (cw + gap), y, cw, h, it[0], it[1], it[2] if len(it) > 2 else style,
                     anchor=anchor, size=size, body_size=body_size, pad=pad)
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
        h = self.cards(x, y, w, h, items, gap, anchor="middle") - y
        cw = (w - gap * (len(items) - 1)) / len(items)
        for i in range(1, len(items)):
            ax = x + i * (cw + gap)
            self.arrow((ax - gap, y + h / 2), (ax, y + h / 2))
        return y + h

    def phase(self, y, h, head, sub, title, lead, items, style="solid", x=L, w=R - L):
        """A period on the left and the flow that happens in it on the right."""
        self.box(x, y, w, h, style="plain")
        self.box(x, y, 110, h, head, sub, style, "center", size=20, pad=4)
        self.text(x + 125, y + 8, w - 140, 18, title, 13, True, DEEP)
        self.text(x + 125, y + 26, w - 140, 17, lead)
        return self.flow(x + 125, y + 50, w - 140, h - 64, items) + 14

    def bars(self, x, y, w, items, name_w=0, top=None):
        """Horizontal bars from one baseline. top: the value of a full-length bar. Returns the bottom.

        items: (name, value, label) or (name, value, label, "on" / "bad").
        """
        self._entries(items, (3, 4), '(名前, 値, 表示) か (名前, 値, 表示, "on" か "bad")')
        rows = [(*it, "")[:4] for it in items]
        for value in (*(row[1] for row in rows), *([] if top is None else [top])):
            if not isinstance(value, (int, float)):
                raise ValueError(f"p.{self.no}: 棒の値と top は数にする。単位は表示に書く: {value!r}")
        top = max(value for _, value, _, _ in rows) if top is None else top
        for name, value, _, kind in rows:
            if not value >= 0:
                raise ValueError(f"p.{self.no}: 棒の値は 0 以上にする: {name} {value}")
            if value > top:
                raise ValueError(f"p.{self.no}: 棒の値が top の {top} を超える: {name} {value}")
            if kind not in BAR_KINDS:
                raise ValueError(f"p.{self.no}: 棒の種類は on か bad にする: {kind}")
        if not name_w:
            name_w = 16 + max(lw for name, *_ in rows for lw, *_ in self._lines(name, 13, W, True))
        sizes = [16 if kind else 14 for *_, kind in rows]
        label_w = 4 + max(lw for (_, _, label, _), size in zip(rows, sizes)
                          for lw, *_ in self._lines(label, size, W, True))
        after = w - name_w - 8          # what the bar and its label share
        if after <= BAR_ROOM:
            raise ValueError(f"p.{self.no}: 棒を描く幅が無い。w を広げる: {w}")
        room = max(BAR_ROOM, after - label_w)
        self._rule(x + name_w, y, 1, ROW * len(rows), name="棒の軸")
        for i, ((name, value, label, kind), size) in enumerate(zip(rows, sizes)):
            cy, on = y + ROW * (i + 0.5), kind == "on"
            self.text(x, cy - 9, name_w - 12, 18, name, 13, on, DEEP if on else TEXT)
            length = max(2, room * value / top) if value else 0
            if length:
                rect = (x + name_w, cy - BAR / 2, length, BAR)
                self.items.append(Item("shape", rect, f"棒 {name}", filled=True))
                self.html.append(f'<div class="{f"track {kind}".strip()}" style="{self._at(*rect)}"></div>')
            self.text(x + name_w + length + 8, cy - 11, after - length, 22, label, size, True,
                      "red" if kind == "bad" else DEEP)
        return y + ROW * len(rows)

    def stats(self, x, y, w, items, gap=24):
        """Figures worth remembering, side by side. items: (figure, what it is). Returns the bottom."""
        self._entries(items, (2,), "(数字, 説明)")
        cw = (w - gap * (len(items) - 1)) / len(items)
        h = max(self.height(what, 13, cw) for _, what in items)
        for i, (figure, what) in enumerate(items):
            cx = x + i * (cw + gap)
            self._rule(cx, y, cw, 1.5, "top", "数字の上の線")
            self.text(cx, y + 8, cw, 46, figure, 34, True, MAIN)
            self.text(cx, y + 56, cw, h, what, 13)
        return y + 56 + h

    def bar(self, y, text, style="soft", x=L, w=R - L, h=32):
        """One line that closes the page."""
        size, pad = (13, 12) if self._fits([(text, 13, False)], w - 24, h - 4) else (12, 9)
        self.box(x, y, w, h, body=text, style=style, anchor="middle", body_size=size, pad=pad)
        return y + h

    def asks(self, y, items, choices="承認 ／ 修正 ／ 保留", x=L, w=R - L, gap=8, h=0):
        """Numbered decisions with a blank for the answer. items: (what, why). h: least height."""
        self._entries(items, (2,), "(お願い, 理由)")
        least = h
        cw = 150 if choices else 0
        tw = w - 72 - (cw + 24 if choices else 0)
        for size, why_size, air in ASK_LOOKS:
            tall = [(self.height(what, size, tw, True), self.height(why, why_size, tw)) for what, why in items]
            if y + sum(max(least, h1 + h2 + air) + gap for h1, h2 in tall) - gap <= BOTTOM:
                break
        for i, ((what, why), (h1, h2)) in enumerate(zip(items, tall), 1):
            h = max(least, h1 + h2 + air)
            ty = y + (h - h1 - h2) / 2
            self.box(x, y, w, h)
            self.pill(x + 14, y + h / 2 - 15, 30, 30, str(i), size=14)
            self.text(x + 58, ty, tw, h1, what, size, True, DEEP)
            self.text(x + 58, ty + h1, tw, h2, why, why_size)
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
    def _title(page, x, y, w, h, text, sizes, colour, tag="h2"):
        """The largest of the sizes that keeps the title on one line, or the last one."""
        size = next((s for s in sizes if page._fits([(text, s, True)], w, s * LEAD)), sizes[-1])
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
            page.text(R - 200, 20, 200, 17, self.label, 12, True, colour, "right")

    # ---- page types -------------------------------------------------------

    @staticmethod
    def _cover_size(page, title, w):
        """The largest size with the title on two lines at most, and no scrap left over by the wrapping."""
        for size in COVER_TITLES:
            lines = page._lines(title, size, w, True)
            scrap = any(wrapped_last and n <= 3 for _, n, wrapped_last in lines)
            if len(lines) <= 2 and not scrap and max(lw for lw, *_ in lines) <= w:
                break
        return size

    @staticmethod
    def _cover_points(page, rows):
        """The topics, with a thin line between them, centred in the right-hand panel."""
        x, w, air = 680, 220, 14
        heights = [page.height(t, 15, w, True) for t in rows]
        y = (H - sum(heights) - 2 * air * len(rows)) / 2
        for i, (t, h) in enumerate(zip(rows, heights)):
            if i:
                page._rule(x, y, w, kind="dim")
            page.text(x, y + air, w, h, t, 15, True, WHITE)
            y += h + 2 * air

    def cover(self, kicker, title, lead, points="", byline=""):
        """points: a sentence, or a list of the topics."""
        if any(q.kind == "cover" for q in self.pages):
            raise ValueError("表紙は 1 枚だけにする")
        p = self._new("cover", None)
        w = 520 if points else R - L
        if points:
            p.html.append(f'<div class="band" style="{p._at(640, 0, W - 640, H)}"></div>')
        p.text(L, 60, w, max(20, p.height(kicker, 14, w, True)), kicker, 14, True, "faint")
        size = self._cover_size(p, title, w)
        title_h, lead_h = p.height(title, size, w, True), p.height(lead, 17, w)
        y = (H - title_h - 16 - lead_h) / 2
        self._title(p, L, y, w, title_h, title, (size,), WHITE, "h1")
        p.text(L, y + title_h + 16, w, lead_h, lead, 17, False, WHITE)
        if byline:
            h = max(17, p.height(byline, 12, w))
            p.text(L, BOTTOM - h, w, h, byline, 12, False, "faint")
        if points:
            self._cover_points(p, [points] if isinstance(points, str) else points)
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
            p.html.append(f'<div class="{"step on" if on else "step"}" style="{p._at(x, 50, cw, 3)}"></div>')
            p.text(x, 60, cw, 18, f"{i:02}　{name}", 13, on, WHITE if on else "faint")
        p.text(L, 165, 180, 130, f"{no:02}", 96, True, WHITE)
        if badge:
            p.box(250, 160, 140, 24, badge, align="center", pad=3)
        self._title(p, 250, 190, R - 250, 54, title, SECTION_TITLES, WHITE)
        p.text(250, 248, R - 250, 44, lead, 16, False, WHITE)
        self._footer(p)
        if cards:       # after the footer: their height follows the text, so the check has to see them
            p.cards(L, 382, R - L, 0, cards, gap=16)
        return p

    def page(self, eyebrow, title, note="", key=None):
        """A content page. Put parts between y=100 and the note."""
        p = self._new("page", key)
        p.text(L, 20, 600, 17, eyebrow, 12, True, MAIN)
        self._title(p, L, 42, R - L, 40, title, PAGE_TITLES, DEEP)
        if note:
            h = p.height("※ " + note, 12, 740)
            y = 522 - h
            p._rule(L, y - 6, 740, name="注釈の線")
            p.floor = min(BOTTOM, y - 6 - NOTE_GAP)
            p.text(L, y, 740, h, "※ " + note, 12, False, MUTE)
        self._footer(p)
        return p

    def highlight(self, badge, title, key=None):
        """A tinted page for what the reader must act on."""
        p = self._new("highlight", key)
        p.pill(L, 30, 116, 26, badge, "deep", 13)
        self._title(p, L, 66, R - L, 40, title, PAGE_TITLES, DEEP)
        self._footer(p)
        return p
