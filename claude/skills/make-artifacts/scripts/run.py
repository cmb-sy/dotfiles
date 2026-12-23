"""Build a deck script twice (keys, then references), check it, write the artifact's files."""
from __future__ import annotations

import importlib.util
import json
import re
import shutil
import sys
from datetime import datetime, timezone
from pathlib import Path

from check import check
from kit import Deck

HERE = Path(__file__).resolve().parent
FONT = "https://fonts.googleapis.com/css2?family=Noto+Sans+JP:wght@400;700&display=swap"


def index(deck, made):
    now = made or datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    return {
        "v": 5, "createdOnFiles": {"v": 1, "at": now}, "lists": "css",
        "format": {"v": 1, "shared": ["project/deck.css"]},
        "title": deck.pages[0].title_text, "order": [p.sid for p in deck.pages], "sections": {},
        "faces": {"noto-sans-jp": {"family": "Noto Sans JP", "href": FONT}}, "designSystems": [],
    }


def section(page):
    return (f'<section id="{page.sid}" class="{page.kind}" lang="ja">\n' + "\n".join(page.html) + "\n</section>\n")


def connector(m):
    """The preview has no x-connector, so draw it."""
    a = dict(re.findall(r'([a-z0-9-]+)="([^"]*)"', m.group(0)))
    colour = re.search(r"color:([^;]+)", a["style"]).group(1)
    dash = ' stroke-dasharray="9 7"' if "dashed" in a["style"] else ""
    end = ' marker-end="url(#ah)"' if a["head"] in ("end", "both") else ""
    start = ' marker-start="url(#ah)"' if a["head"] == "both" or "head-start" in a else ""
    x1, y1, x2, y2 = (float(a[k]) for k in ("x1", "y1", "x2", "y2"))
    if end:
        x2, y2 = x2 - 10 * ((x2 > x1) - (x2 < x1)), y2 - 10 * ((y2 > y1) - (y2 < y1))
    return (f'<svg style="left:0; top:0; overflow:visible" width="1920" height="1080"><line x1="{x1}" y1="{y1}" '
            f'x2="{x2}" y2="{y2}" stroke-width="3" style="stroke:{colour}"{dash}{end}{start}/></svg>')


def preview(deck, css):
    """One local page that looks like the deck, to check before anything is published."""
    body = re.sub(r"<x-connector.*?</x-connector>", connector, "".join(section(p) for p in deck.pages))
    return f"""<!DOCTYPE html><html lang="ja"><head><meta charset="utf-8"><title>preview</title>
<link rel="stylesheet" href="{FONT}"><style>@page {{ size: 1920px 1080px; margin: 0 }}
body {{ margin: 0; -webkit-print-color-adjust: exact }}
section {{ position: relative; width: 1920px; height: 1080px; overflow: hidden; break-after: page }}
table {{ border-collapse: collapse; table-layout: fixed }} td, th {{ position: relative }}
td::after, th::after {{ content: ""; position: absolute; left: 0; right: 0; bottom: 0; height: 2px;
  background: #cfd8d3 }}
{css}</style></head><body><svg width="0" height="0" style="position:absolute"><defs>
<marker id="ah" orient="auto-start-reverse" markerWidth="5" markerHeight="5" refX="1" refY="2"><path d="M0 0L4 2L0 4Z"
fill="context-stroke"/></marker></defs></svg>{body}</body></html>"""


def main():
    src, out = Path(sys.argv[1]), Path(sys.argv[2])
    spec = importlib.util.spec_from_file_location("deck_script", src)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    if not hasattr(mod, "build"):
        sys.exit(f"make-artifacts: {src.name} に build(d) が無い")
    try:
        first = Deck()
        mod.build(first)
        deck = Deck(refs=first.keys)
        mod.build(deck)
    except ValueError as e:
        sys.exit(f"make-artifacts: {e}")
    if not deck.pages:
        sys.exit("make-artifacts: ページが 1 枚も無い")
    found = check(deck)
    for no, level, msg in found:
        print(f"{level} p.{no}: {msg}")
    # Written by whoever published the deck: the first publish fixes the creation time.
    record = src.with_suffix(".artifact.json")
    made = json.loads(record.read_text()).get("createdAt") if record.exists() else None
    slides = out / "project/slides"
    slides.mkdir(parents=True, exist_ok=True)
    (out / "project/deck.json").write_text(json.dumps(index(deck, made), ensure_ascii=False, indent=1))
    shutil.copyfile(HERE / "deck.css", out / "project/deck.css")
    for p in deck.pages:
        (slides / f"{p.sid}.html").write_text(section(p))
    (out / "preview.html").write_text(preview(deck, (HERE / "deck.css").read_text()))
    ng = sum(lv == "NG" for _, lv, _ in found)
    print(f"{len(deck.pages)} ページ・NG {ng} 件・注意 {len(found) - ng} 件: {out}")
    return 3 if ng else 0


if __name__ == "__main__":
    sys.exit(main())
