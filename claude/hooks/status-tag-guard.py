#!/usr/bin/env python3
"""Stop フック: ターンを終える応答の 1 行目が状態の札でなければ、終了を止めて書き直させる。

札は `【完了】`・`【要判断】`・`【サブエージェント待ち】`・`【相手待ち】`・`【失敗】`・`【回答】` の 6 つ（~/.claude/CLAUDE.md「報告の書式」）。
見るのは、このターンの最後のアシスタントのテキストの、空でない最初の行。途中経過の行は札より前の別のテキストに書くので対象にならない。
herdr の一覧は札が無いと【あなた待ち】と出すため、札の付け忘れを止める。
同じセッションで続けて止めるのは MAX_CONSECUTIVE_BLOCKS 回まで。
"""
import json
import os
import re
import sys
import tempfile

TAG_LINE = re.compile(r"^`?【(完了|要判断|サブエージェント待ち|相手待ち|失敗|回答)】`?\s*$")
MAX_CONSECUTIVE_BLOCKS = 2


def _is_user_prompt(e):
    if e.get("type") != "user":
        return False
    content = (e.get("message") or {}).get("content")
    if isinstance(content, str):
        return True
    return any(isinstance(c, dict) and c.get("type") == "text" for c in (content or []))


def last_assistant_text(path):
    """このターン（最後のユーザーの発言より後）の最後のアシスタントの本文。無ければ空。"""
    text = ""
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                try:
                    e = json.loads(line)
                except Exception:
                    continue
                if _is_user_prompt(e):
                    text = ""
                    continue
                if e.get("type") != "assistant":
                    continue
                msg = e.get("message") or {}
                parts = [c.get("text", "") for c in msg.get("content", [])
                         if isinstance(c, dict) and c.get("type") == "text"]
                if parts:
                    text = "\n".join(parts)
    except Exception:
        return ""
    return text


def has_tag(text):
    for line in text.splitlines():
        if line.strip():
            return bool(TAG_LINE.match(line.strip()))
    return True


def _counter_path(session_id):
    safe = re.sub(r"[^A-Za-z0-9_-]", "", session_id or "nosession")[:80]
    return os.path.join(tempfile.gettempdir(), f"status-tag-guard-{safe}.count")


def main():
    try:
        data = json.load(sys.stdin)
    except Exception:
        return 0
    counter = _counter_path(data.get("session_id"))
    text = data.get("last_assistant_message") or last_assistant_text(data.get("transcript_path") or "")
    if not text or has_tag(text):
        try:
            open(counter, "w").write("0")
        except Exception:
            pass
        return 0
    try:
        n = int(open(counter).read().strip() or 0)
    except Exception:
        n = 0
    if n >= MAX_CONSECUTIVE_BLOCKS:
        return 0
    try:
        open(counter, "w").write(str(n + 1))
    except Exception:
        pass
    print(json.dumps({
        "decision": "block",
        "reason": "ターンを終える応答の 1 行目に状態の札が無い（~/.claude/CLAUDE.md「報告の書式」）。"
                  "`【完了】`・`【要判断】`・`【サブエージェント待ち】`・`【相手待ち】`・`【失敗】`・`【回答】` のどれかを 1 行目に置き、"
                  "結論・3 つの塊の形で書き直す。サブエージェントや長いコマンドを待つだけなら `【サブエージェント待ち】`、人を待つなら `【相手待ち】`。",
    }, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
