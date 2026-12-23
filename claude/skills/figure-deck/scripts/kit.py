"""Slide parts for figure-deck. Units are points on a 960x540 page.

Every part is a native PowerPoint object, so the result stays editable. Each
part also records where its ink lands; check.py reads those records.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field

from lxml import etree
from pptx import Presentation
from pptx.dml.color import RGBColor
from pptx.enum.dml import MSO_LINE
from pptx.enum.shapes import MSO_CONNECTOR, MSO_SHAPE
from pptx.enum.text import MSO_ANCHOR, PP_ALIGN
from pptx.oxml.ns import qn
from pptx.util import Pt

import icons
from measure import wrap

W, H = 960, 540
L, R = 60, 900            # left and right edge of the content
FONT, BODY_FONT = "Yu Gothic", "Yu Gothic Medium"     # the regular weight is too thin at 12pt
LEAD = 1.35               # line height as a multiple of the font size

BLUE, NAVY, SOFT, WHITE = "0050A0", "001E5E", "E3EDF6", "FFFFFF"
TEXT, MUTE, RULE, PALE = "4D4D4D", "6F7378", "D0D4D8", "F1F2F4"
RED, PINK = "D9485F", "FCE8E8"

# style: fill, line, title colour, body colour, dashed
STYLES = {
    "card":   (WHITE, BLUE, NAVY, TEXT, False),
    "soft":   (SOFT, BLUE, NAVY, TEXT, False),
    "solid":  (BLUE, BLUE, WHITE, WHITE, False),
    "navy":   (NAVY, NAVY, WHITE, WHITE, False),
    "plain":  (WHITE, MUTE, NAVY, TEXT, False),
    "mute":   (PALE, MUTE, NAVY, TEXT, False),
    "warn":   (PINK, RED, NAVY, TEXT, False),
    "stop":   (WHITE, RED, NAVY, TEXT, True),
    "later":  (WHITE, BLUE, NAVY, TEXT, True),
    "none":   (WHITE, MUTE, NAVY, TEXT, True),
}
ALIGN = {"left": PP_ALIGN.LEFT, "center": PP_ALIGN.CENTER, "right": PP_ALIGN.RIGHT}
ANCHOR = {"top": MSO_ANCHOR.TOP, "middle": MSO_ANCHOR.MIDDLE}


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


def rgb(value):
    value = value.lstrip("#")
    if not re.fullmatch(r"[0-9A-Fa-f]{6}", value):
        raise ValueError(f"色は 0050A0 のような 6 桁で書く: {value}")
    return RGBColor.from_string(value.upper())


def style_of(name):
    if name not in STYLES:
        raise ValueError(f"style は {', '.join(STYLES)} のどれかにする: {name}")
    return STYLES[name]


def spans(line, bold):
    """Split '**bold** rest' into (text, bold) runs. 2**10 is left as it is."""
    parts = re.split(r"(?<![0-9A-Za-z])\*\*(.+?)\*\*(?![0-9A-Za-z])", line)
    out = [(part, bold or i % 2 == 1) for i, part in enumerate(parts) if part]
    return out or [("", bold)]


class Page:
    def __init__(self, deck, slide, no, kind):
        self.deck, self.slide, self.no, self.kind = deck, slide, no, kind
        self.items: list[Item] = []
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

    def _fill_text(self, tf, paras, x, y, w, h, align, anchor, pad, name):
        """paras: list of (text, size, bold, colour). Returns the text's record."""
        if align not in ALIGN or anchor not in ANCHOR:
            raise ValueError(f"p.{self.no}: align は {', '.join(ALIGN)}、anchor は {', '.join(ANCHOR)}: "
                             f"{align} / {anchor}")
        tf.word_wrap = True
        tf.margin_left = tf.margin_right = Pt(pad)
        tf.margin_top = Pt(pad if anchor == "top" else 0)
        tf.margin_bottom = Pt(0)
        tf.vertical_anchor = ANCHOR[anchor]
        lines, first = [], True
        for text, size, bold, colour in paras:
            for raw in self._refs(text).split("\n"):
                p = tf.paragraphs[0] if first else tf.add_paragraph()
                first = False
                p.alignment = ALIGN[align]
                p.line_spacing = Pt(size * LEAD)
                p.space_before = p.space_after = Pt(0)
                runs = spans(raw, bold)
                for t, b in runs:
                    self._run(p, t, size, b, colour)
                lines += [(lw, size, n, last) for lw, n, last in wrap(runs, size, w - 2 * pad)]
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
    def _run(p, t, size, bold, colour):
        r = p.add_run()
        r.text = t
        face = FONT if bold else BODY_FONT
        r.font.size, r.font.bold, r.font.name = Pt(size), bold, face
        r.font.color.rgb = rgb(colour)
        rpr = r._r.get_or_add_rPr()
        rpr.set("lang", "ja-JP")
        etree.SubElement(rpr, qn("a:ea")).set("typeface", face)

    @staticmethod
    def _plain(s):
        """Drop the theme style: it brings a shadow with it."""
        st = s._element.find(qn("p:style"))
        if st is not None:
            s._element.remove(st)

    def _shape(self, x, y, w, h, fill=None, line=None, dash=False, kind=MSO_SHAPE.RECTANGLE):
        if w <= 0 or h <= 0:
            raise ValueError(f"p.{self.no}: 幅と高さは正の数にする: {w} x {h}")
        s = self.slide.shapes.add_shape(kind, Pt(x), Pt(y), Pt(w), Pt(h))
        self._plain(s)
        s.fill.solid()
        s.fill.fore_color.rgb = rgb(fill)
        if line:
            s.line.color.rgb, s.line.width = rgb(line), Pt(1.25)
            if dash:
                s.line.dash_style = MSO_LINE.DASH
        else:
            s.line.fill.background()
        return s

    def text(self, x, y, w, h, text, size=12, bold=False, color=TEXT, align="left",
             anchor="top"):
        """Free text with no box."""
        s = self.slide.shapes.add_textbox(Pt(x), Pt(y), Pt(w), Pt(h))
        self.items.append(self._fill_text(s.text_frame, [(text, size, bold, color)],
                                          x, y, w, h, align, anchor, 0, str(text)[:20]))
        return s

    def box(self, x, y, w, h, title="", body="", style="card", align="left", anchor=None,
            size=13, body_size=12, pad=9):
        """A rectangle with an optional bold title and a body."""
        fill, line, tc, bc, dash = style_of(style)
        s = self._shape(x, y, w, h, fill, line, dash)
        name = str(title or body)[:20]
        self.items.append(Item("shape", (x, y, w, h), name or "箱", filled=True))
        paras = [p for p in ((title, size, True, tc), (body, body_size, False, bc)) if p[0]]
        if paras:
            self.items.append(self._fill_text(
                s.text_frame, paras, x, y, w, h, align,
                anchor or ("middle" if align == "center" else "top"), pad, name))
        return s

    def frame(self, x, y, w, h, label="", style="plain"):
        """An enclosure. Draw it before the things it holds. Label sits top left."""
        return self.box(x, y, w, h, title=label, style=style, size=12, pad=7)

    def pill(self, x, y, w, h, text, style="solid", size=12):
        """A small filled label. May sit on top of an arrow."""
        return self.box(x, y, w, h, title=text, style=style, align="center", size=size, pad=3)

    def tag(self, cx, y, text, style="warn", size=11):
        """A label as wide as its text, centred on cx. Returns its bottom."""
        w = max(lw for lw, *_ in wrap(spans(self._refs(text), True), size, 9999)) + 16
        self.pill(cx - w / 2, y, w, size * 1.9, text, style, size)
        return y + size * 1.9

    def icon(self, name, x, y, size=36):
        self.slide.shapes.add_picture(icons.png(name), Pt(x), Pt(y), Pt(size), Pt(size))
        self.items.append(Item("image", (x, y, size, size), name, filled=True))

    def node(self, cx, cy, icon, name="", sub="", size=36, tag="", w=110):
        """An icon centred on (cx, cy) with its name below. Returns the bottom."""
        self.icon(icon, cx - size / 2, cy - size / 2, size)
        y = cy + size / 2 + 3
        for text, bold, colour in ((name, True, NAVY), (sub, False, TEXT)):
            if text:
                h = self.height(text, 12, w, bold)
                self.text(cx - w / 2, y, w, h, text, 12, bold, colour, "center")
                y += h
        return self.tag(cx, y + 3, tag) if tag else y

    def arrow(self, *points, dash=False, color=BLUE, both=False, head=True):
        """A line through the points with a head at the end. Right angles only."""
        if len(points) < 2:
            raise ValueError(f"p.{self.no}: arrow には点が 2 つ以上要る")
        for a, b in zip(points, points[1:]):
            if a == b:
                raise ValueError(f"p.{self.no}: 長さの無い矢印: {a}")
            if a[0] != b[0] and a[1] != b[1]:
                raise ValueError(f"p.{self.no}: 矢印は水平か垂直だけにする: {a} → {b}")
        pts = [(Pt(a), Pt(b)) for a, b in points]
        if len(pts) == 2:
            s = self.slide.shapes.add_connector(MSO_CONNECTOR.STRAIGHT, *pts[0], *pts[1])
        else:
            fb = self.slide.shapes.build_freeform(*pts[0])
            fb.add_line_segments(pts[1:], close=False)
            s = fb.convert_to_shape()
            s.fill.background()
        self._plain(s)
        s.line.color.rgb, s.line.width = rgb(color), Pt(1.5)
        if dash:
            s.line.dash_style = MSO_LINE.DASH
        ln = s.line._get_or_add_ln()
        for end, on in (("a:headEnd", both), ("a:tailEnd", head)):
            if on:
                etree.SubElement(ln, qn(end)).set("type", "triangle")
        self._record_line(points, "矢印")
        return s

    def _record_line(self, points, name):
        xs, ys = [p[0] for p in points], [p[1] for p in points]
        self.items.append(Item("line", (min(xs), min(ys), max(xs) - min(xs), max(ys) - min(ys)),
                               name, points=list(points)))

    def num(self, cx, cy, n, size=20):
        """A numbered circle. May sit on top of an arrow."""
        x, y, name = cx - size / 2, cy - size / 2, f"番号 {n}"
        s = self._shape(x, y, size, size, NAVY, kind=MSO_SHAPE.OVAL)
        self.items.append(Item("shape", (x, y, size, size), name, filled=True))
        self.items.append(self._fill_text(s.text_frame, [(str(n), 12, True, WHITE)],
                                          x, y, size, size, "center", "middle", 0, name))

    # ---- composed parts ---------------------------------------------------

    def heading(self, x, y, text, w=400):
        """A bold line above a group. Returns where the group starts."""
        self.text(x, y, w, 13 * LEAD, text, 13, True, NAVY)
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
        """A native table. hl / bad: columns to tint blue / red. Returns the bottom."""
        grid = [header, *rows]
        if any(len(r) != len(widths) for r in grid):
            raise ValueError(f"p.{self.no}: 表の列の数がそろっていない")
        pad = 8

        def bold(ri, ci):
            return ri == 0 or (bold_first and ci == 0)
        heights = [max(self.height(c or " ", size, widths[ci] - 2 * pad, bold(ri, ci))
                       for ci, c in enumerate(row)) + 12 for ri, row in enumerate(grid)]
        t = self.slide.shapes.add_table(len(grid), len(widths), Pt(x), Pt(y),
                                        Pt(sum(widths)), Pt(sum(heights))).table
        pr = t._tbl.tblPr
        pr.set("firstRow", "0")
        pr.set("bandRow", "0")
        pr.find(qn("a:tableStyleId")).text = "{2D5ABB26-0587-4C30-8999-92F81FD0307C}"  # no style
        for ci, cw in enumerate(widths):
            t.columns[ci].width = Pt(cw)
        for ri, row in enumerate(grid):
            t.rows[ri].height = Pt(heights[ri])
            cx = x
            for ci, cell in enumerate(row):
                c, rect = t.cell(ri, ci), (cx, y, widths[ci], heights[ri])
                fill = BLUE if ri == 0 else SOFT if ci in hl else PINK if ci in bad else WHITE
                colour = WHITE if ri == 0 else NAVY if bold(ri, ci) else TEXT
                c.fill.solid()
                c.fill.fore_color.rgb = rgb(fill)
                name = f"表 {ri + 1} 行 {ci + 1} 列"
                self.items.append(Item("shape", rect, name, filled=True))
                self.items.append(self._cell_text(c, (cell, size, bold(ri, ci), colour), rect, pad, name))
                cx += widths[ci]
            y += heights[ri]
        return y

    def _cell_text(self, c, para, rect, pad, name):
        it = self._fill_text(c.text_frame, [para], *rect, "left", "middle", pad, name)
        c.margin_left = c.margin_right = Pt(pad)
        c.margin_top = c.margin_bottom = Pt(3)
        c.vertical_anchor = MSO_ANCHOR.MIDDLE
        ln = etree.Element(qn("a:lnB"))
        ln.set("w", "9525")
        etree.SubElement(etree.SubElement(ln, qn("a:solidFill")), qn("a:srgbClr")).set("val", RULE)
        c._tc.get_or_add_tcPr().insert(0, ln)       # borders must precede the fill
        return it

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
        self.text(x + 125, y + 8, w - 140, 18, title, 13, True, NAVY)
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
            self.text(x + 58, ty, tw, h1, what, 14, True, NAVY)
            self.text(x + 58, ty + h1, tw, h2, why)
            if choices:
                self.box(x + w - cw - 12, y + h / 2 - 15, cw, 30, body=choices, style="none",
                         align="center", pad=3)
            y += h + gap
        return y - gap


class Deck:
    def __init__(self, refs=None):
        self.prs = Presentation()
        self.prs.slide_width, self.prs.slide_height = Pt(W), Pt(H)
        self._theme_font()
        self.pages: list[Page] = []
        self.keys: dict[str, int] = {}
        self.known = refs           # None on the first pass, which only collects keys
        self.chapters: list[str] = []
        self.label = ""

    def _theme_font(self):
        """Text typed later in PowerPoint should come out in the same font."""
        rel = next(r for r in self.prs.slide_masters[0].part.rels.values()
                   if r.reltype.endswith("/theme"))
        root = etree.fromstring(rel.target_part.blob)
        for tag, face in (("majorFont", FONT), ("minorFont", BODY_FONT)):
            for k in ("latin", "ea"):
                root.find(f".//{qn('a:' + tag)}/{qn('a:' + k)}").set("typeface", face)
        rel.target_part._blob = etree.tostring(root, xml_declaration=True, encoding="UTF-8",
                                               standalone=True)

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

    def _new(self, kind, key, bg=None):
        slide = self.prs.slides.add_slide(self.prs.slide_layouts[5])    # title only
        if bg:
            slide.background.fill.solid()
            slide.background.fill.fore_color.rgb = rgb(bg)
        page = Page(self, slide, len(self.pages) + 1, kind)
        self.pages.append(page)
        if key:
            if key in self.keys:
                raise ValueError(f"key が重なっている: {key}")
            self.keys[key] = page.no
        return page

    @staticmethod
    def _title(page, x, y, w, h, text, size, colour):
        """The real title placeholder, so the outline view lists the pages."""
        s = page.slide.shapes.title
        s._element.getparent().append(s._element)       # above the blocks drawn so far
        s.left, s.top, s.width, s.height = Pt(x), Pt(y), Pt(w), Pt(h)
        page.title_text = page._refs(text)
        page.items.append(page._fill_text(s.text_frame, [(text, size, True, colour)],
                                          x, y, w, h, "left", "middle", 0, "題"))

    def _footer(self, page):
        s = page.text(R - 40, 492, 40, 17, str(page.no), 12, False, MUTE, "right")
        r = s.text_frame.paragraphs[0].runs[0]._r       # turn it into a live number
        fld = etree.Element(qn("a:fld"))
        fld.set("id", "{B6F15528-21DE-4FAA-801E-634DDDAF4B2B}")
        fld.set("type", "slidenum")
        for child in list(r):
            fld.append(child)
        r.getparent().replace(r, fld)
        self._label(page, WHITE if page.kind == "section" else MUTE)
        page.fixed = len(page.items)

    def _label(self, page, colour):
        if self.label:
            page.text(R - 200, 14, 200, 16, self.label, 11, True, colour, "right")

    # ---- page types -------------------------------------------------------

    def cover(self, kicker, title, lead, points="", byline=""):
        p = self._new("cover", None)
        p._shape(0, 0, W, 320, BLUE)
        p.text(L, 152, R - L, 19, kicker, 14, True, WHITE)
        self._title(p, L, 178, R - L, 52, title, 36, WHITE)
        p.text(L, 238, R - L, 46, lead, 16, False, WHITE)
        if points:
            p.text(L, 356, R - L, 46, points, 16, True, NAVY)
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
        p._shape(0, 0, W, 350, BLUE)
        gap = 8
        cw = (R - L - gap * (len(self.chapters) - 1)) / len(self.chapters)
        for i, name in enumerate(self.chapters, 1):
            x, on = L + (i - 1) * (cw + gap), i == no
            p._shape(x, 36, cw, 3, WHITE if on else "5C90C4")
            p.text(x + 10, 46, cw - 10, 18, f"{i:02}　{name}", 13, on, WHITE if on else "C9DCEE")
        p.text(L, 165, 180, 130, f"{no:02}", 96, True, WHITE)
        if badge:
            p.box(250, 160, 140, 24, badge, align="center", pad=3)
        self._title(p, 250, 190, R - 250, 52, title, 38, WHITE)
        p.text(250, 248, R - 250, 44, lead, 16, False, WHITE)
        if cards:
            p.cards(L, 382, R - L, 90, cards, gap=16)
        self._footer(p)
        return p

    def page(self, eyebrow, title, note="", key=None):
        """A content page. Put parts between y=100 and the note."""
        p = self._new("page", key)
        p.text(L, 36, R - L, 18, eyebrow, 13, True, BLUE)
        self._title(p, L, 57, R - L, 34, title, 24, NAVY)
        if note:
            h = p.height("※ " + note, 11, 740)
            y = 520 - h
            ln = p.slide.shapes.add_connector(MSO_CONNECTOR.STRAIGHT, Pt(L), Pt(y - 6), Pt(800), Pt(y - 6))
            p._plain(ln)
            ln.line.color.rgb, ln.line.width = rgb(RULE), Pt(0.75)
            p._record_line([(L, y - 6), (800, y - 6)], "注釈の線")
            p.text(L, y, 740, h, "※ " + note, 11, False, MUTE)
        self._footer(p)
        return p

    def highlight(self, badge, title, key=None):
        """A tinted page for what the reader must act on."""
        p = self._new("highlight", key, SOFT)
        p.pill(L, 36, 116, 26, badge, "navy", 13)
        self._title(p, L, 69, R - L, 34, title, 24, NAVY)
        self._footer(p)
        return p
