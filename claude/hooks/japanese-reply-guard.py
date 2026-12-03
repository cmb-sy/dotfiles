#!/usr/bin/env python3
"""Stop フック: 最後の応答が英語に崩れていたら、終了を止めて日本語で書き直させる。

最後のアシスタントのテキストから、コードブロック・インラインコード・URL を除き、
日本語の文字（ひらがな・カタカナ・漢字）が英字より少なければ block する。
短い応答（英字 40 字未満）と、stop_hook_active のとき（書き直しの後）は何もしない。
"""
import json
import re
import sys


def last_assistant_text(path):
    text = ""
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                try:
                    e = json.loads(line)
                except Exception:
                    continue
                if e.get("type") != "assistant":
                    continue
                msg = e.get("message") or {}
                parts = [c.get("text", "") for c in msg.get("content", []) if isinstance(c, dict) and c.get("type") == "text"]
                if parts:
                    text = "\n".join(parts)
    except Exception:
        return ""
    return text


def is_english(text):
    t = re.sub(r"```.*?```", " ", text, flags=re.S)
    t = re.sub(r"`[^`]*`", " ", t)
    t = re.sub(r"https?://\S+", " ", t)
    t = re.sub(r"(/[\w.\-]+)+", " ", t)
    ja = len(re.findall(r"[぀-ヿ一-鿿]", t))
    en = len(re.findall(r"[A-Za-z]", t))
    return en >= 40 and ja < en


MAX_CONSECUTIVE_BLOCKS = 2


def _counter_path(session_id):
    import os
    import tempfile
    safe = re.sub(r"[^A-Za-z0-9_-]", "", session_id or "nosession")[:80]
    return os.path.join(tempfile.gettempdir(), f"ja-guard-{safe}.count")


def _read_count(path):
    try:
        return int(open(path).read().strip() or 0)
    except Exception:
        return 0


def main():
    try:
        data = json.load(sys.stdin)
    except Exception:
        return 0
    # stop_hook_active でも確かめる (block の後に続いた応答が英語のまま通った)。
    # 無限に止めないよう、同じセッションで続けて止めるのは MAX_CONSECUTIVE_BLOCKS 回まで
    counter = _counter_path(data.get("session_id"))
    text = last_assistant_text(data.get("transcript_path") or "")
    if not (text and is_english(text)):
        try:
            open(counter, "w").write("0")
        except Exception:
            pass
        return 0
    n = _read_count(counter)
    if n >= MAX_CONSECUTIVE_BLOCKS:
        return 0
    try:
        open(counter, "w").write(str(n + 1))
    except Exception:
        pass
    if True:
        print(json.dumps({
            "decision": "block",
            "reason": "応答が英語になっている。ユーザーへの応答は日本語で書く決まり（~/.claude/CLAUDE.md「言語」）。直前の応答を、同じ内容のまま日本語で書き直す（識別子・コマンドは原文のまま）。",
        }, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
