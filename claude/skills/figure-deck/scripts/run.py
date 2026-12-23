"""Build a deck script twice (keys, then references), check it, save the pptx."""
from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

from check import check
from kit import Deck


def main():
    src, out = Path(sys.argv[1]), Path(sys.argv[2])
    spec = importlib.util.spec_from_file_location("deck_script", src)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    if not hasattr(mod, "build"):
        sys.exit(f"figure-deck: {src.name} に build(d) が無い")
    try:
        first = Deck()
        mod.build(first)
        deck = Deck(refs=first.keys)
        mod.build(deck)
    except ValueError as e:
        sys.exit(f"figure-deck: {e}")
    if not deck.pages:
        sys.exit("figure-deck: ページが 1 枚も無い")
    found = check(deck)
    for no, level, msg in found:
        print(f"{level} p.{no}: {msg}")
    deck.prs.core_properties.title = deck.pages[0].title_text
    deck.prs.core_properties.author = ""
    deck.prs.save(out)
    ng = sum(lv == "NG" for _, lv, _ in found)
    print(f"{len(deck.pages)} ページ・NG {ng} 件・注意 {len(found) - ng} 件: {out}")
    return 3 if ng else 0


if __name__ == "__main__":
    sys.exit(main())
