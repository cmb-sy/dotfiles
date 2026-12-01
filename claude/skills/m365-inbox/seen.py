#!/usr/bin/env python3
"""Teams の投稿 id のうち、一覧に出したものを記録して除く。

  seen.py filter              stdin の id 配列から未取得のものを入力順で出す
  seen.py add [--now EPOCH]   stdin の id 配列を記録し、30 日より古い記録を消す。記録後の件数を出す

記録先は ~/.local/state/m365-inbox/seen.json（M365_INBOX_SEEN で上書き可）。
"""
import argparse
import json
import os
import sys
import tempfile
import time

RETENTION = 30 * 86400
DEFAULT_PATH = os.path.expanduser("~/.local/state/m365-inbox/seen.json")


def seen_path():
    return os.environ.get("M365_INBOX_SEEN") or DEFAULT_PATH


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except FileNotFoundError:
        return {}
    except (OSError, ValueError) as e:
        print(f"m365-inbox: {path} を読めないため空として扱う ({e.__class__.__name__})", file=sys.stderr)
        return {}
    ids = data.get("ids") if isinstance(data, dict) else None
    if not isinstance(ids, dict):
        print(f"m365-inbox: {path} の形が違うため空として扱う", file=sys.stderr)
        return {}
    return {str(k): v for k, v in ids.items()
            if isinstance(v, (int, float)) and not isinstance(v, bool)}


def save(path, ids):
    d = os.path.dirname(path) or "."
    os.makedirs(d, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".seen-", suffix=".json")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump({"ids": ids}, f, ensure_ascii=False)
    os.replace(tmp, path)


def read_ids():
    raw = json.load(sys.stdin)
    if not isinstance(raw, list):
        raise SystemExit("m365-inbox: stdin は id の JSON 配列にする")
    return [str(x) for x in raw]


def main(argv=None):
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("filter")
    a = sub.add_parser("add")
    a.add_argument("--now", type=float, default=None)
    args = p.parse_args(argv)

    path = seen_path()
    ids = read_ids()
    recorded = load(path)

    if args.cmd == "filter":
        out, emitted = [], set()
        for i in ids:
            if i not in recorded and i not in emitted:
                out.append(i)
                emitted.add(i)
        print(json.dumps(out, ensure_ascii=False))
        return 0

    now = time.time() if args.now is None else args.now
    for i in ids:
        recorded.setdefault(i, now)
    recorded = {k: v for k, v in recorded.items() if now - v <= RETENTION}
    save(path, recorded)
    print(len(recorded))
    return 0


if __name__ == "__main__":
    sys.exit(main())
