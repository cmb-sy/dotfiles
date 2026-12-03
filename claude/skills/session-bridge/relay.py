#!/usr/bin/env python3
"""session-bridge でやり取りする 2 つのセッション（herdr のペイン）を見張り、届いていない
メッセージを相手のペインで開かせる。人の判断が要る・往復が終わった・一定時間たった、の
いずれかで 1 行の JSON を出して終わる（呼んだ Claude がそれを報告し、また起動する）。

前提: herdr 0.x の `pane get` が result.pane.{cwd,agent_status,agent_session.value} を返す。
Claude Code の会話ログは ~/.claude*/projects/*/<session id>.jsonl にある。
"""
from __future__ import annotations

import argparse
import glob
import json
import os
import subprocess
import sys
import time

BRIDGE = os.path.expanduser("~/.local/state/session-bridge")
STATE_DIR = os.path.expanduser("~/.local/state/bridge-relay")
READY = {"idle", "done"}


def sh(*args: str) -> str:
    return subprocess.run(args, capture_output=True, text=True, check=True).stdout


def pane(pid: str) -> dict:
    p = json.loads(sh("herdr", "pane", "get", pid))["result"]["pane"]
    sess = (p.get("agent_session") or {}).get("value")
    log = None
    if sess:
        hits = sorted(glob.glob(os.path.expanduser(f"~/.claude*/projects/*/{sess}.jsonl")),
                      key=os.path.getmtime)
        log = hits[-1] if hits else None
    return {"id": pid, "cwd": p.get("cwd", ""), "status": p.get("agent_status", "unknown"), "log": log}


def read_log(path: str | None) -> list[dict]:
    if not path:
        return []
    out = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            try:
                out.append(json.loads(line))
            except json.JSONDecodeError:
                continue
    return out


def last_text(entries: list[dict]) -> str:
    for d in reversed(entries):
        if d.get("type") != "assistant":
            continue
        for x in (d.get("message") or {}).get("content") or []:
            if isinstance(x, dict) and x.get("type") == "text" and x["text"].strip():
                lines = [l.strip(" `") for l in x["text"].splitlines() if l.strip()]
                return " / ".join(lines[:3])[:300]
    return ""


def pending_question(entries: list[dict]) -> dict | None:
    """最後の AskUserQuestion に答えが付いていなければ、その入力（questions）を返す。"""
    answered: set[str] = set()
    for d in reversed(entries):
        content = (d.get("message") or {}).get("content")
        if not isinstance(content, list):
            continue
        for x in content:
            if not isinstance(x, dict):
                continue
            if x.get("type") == "tool_result":
                answered.add(x.get("tool_use_id"))
            if x.get("type") == "tool_use" and x.get("name") == "AskUserQuestion":
                if x.get("id") in answered:
                    return None
                return {"tool_use_id": x.get("id"), "questions": x.get("input", {}).get("questions") or []}
    return None


def belongs(pane_cwd: str, repo: str) -> bool:
    a, b = os.path.realpath(pane_cwd), os.path.realpath(repo)
    return a == b or a.startswith(b + os.sep) or b.startswith(a + os.sep)


def messages(thread: str | None) -> list[dict]:
    out = []
    for meta_path in glob.glob(os.path.join(BRIDGE, "*", "meta.json")):
        try:
            m = json.load(open(meta_path, encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            continue
        m["slug"] = os.path.basename(os.path.dirname(meta_path))
        m.setdefault("thread_id", m["slug"])
        if thread is None or m["thread_id"] == thread:
            out.append(m)
    return sorted(out, key=lambda m: m.get("created_at", ""))


def opened(entries: list[dict], slug: str) -> bool:
    return any(slug in json.dumps((d.get("message") or {}).get("content"), ensure_ascii=False)
               for d in entries if d.get("type") == "user")


def tool_result(entries: list[dict], tool_use_id: str) -> str:
    for d in reversed(entries):
        c = (d.get("message") or {}).get("content")
        for x in c if isinstance(c, list) else []:
            if isinstance(x, dict) and x.get("type") == "tool_result" and x.get("tool_use_id") == tool_use_id:
                return json.dumps(x.get("content"), ensure_ascii=False)
    return ""


def answer(pid: str, choice: int | None, text: str | None) -> dict:
    """止まっている AskUserQuestion に、選択肢の番号（1 始まり）か自由記述で答える。
    1 問・単一選択の質問だけを扱う。答えが会話ログに載ったかで確かめる。"""
    p = pane(pid)
    q = pending_question(read_log(p["log"]))
    if not q:
        return {"ok": False, "reason": "このペインに答え待ちの質問がない"}
    qs = q["questions"]
    if len(qs) != 1 or qs[0].get("multiSelect"):
        return {"ok": False, "reason": "複数の質問か複数選択なので、そのペインで直接答えてほしい"}
    n = len(qs[0].get("options") or [])
    if text is None and not (choice and 1 <= choice <= n):
        return {"ok": False, "reason": f"番号は 1〜{n}"}
    # 出たばかりの質問はカーソルが 1 番目にある。Up は一周して最下段（Chat about this）に行くので使わない。
    # 選択肢の下に「Type something」（n+1 番目）が並ぶ
    steps = (choice - 1) if text is None else n
    if steps:
        sh("herdr", "pane", "send-keys", p["id"], *(["Down"] * steps))
    time.sleep(0.5)
    if text is not None:
        sh("herdr", "pane", "send-text", p["id"], text)
        time.sleep(0.5)
    sh("herdr", "pane", "send-keys", p["id"], "Enter")
    for _ in range(20):
        time.sleep(1)
        entries = read_log(p["log"])
        if pending_question(entries) is None:
            res = tool_result(entries, q["tool_use_id"])
            if "doesn't want to proceed" in res or "rejected" in res:
                return {"ok": False, "reason": "質問が取り消された（選択肢でない操作が入った）。文で答えを送り直す", "result": res[:200]}
            return {"ok": True, "pane": pid, "answered": text if text is not None else qs[0]["options"][choice - 1]["label"]}
    return {"ok": False, "reason": "入力したが、会話ログに答えが載らない。ペインの画面を確かめる"}


def deliver(p: dict, slug: str) -> None:
    sh("herdr", "pane", "send-text", p["id"], f"/session-bridge open {slug}")
    time.sleep(1)
    sh("herdr", "pane", "send-keys", p["id"], "Enter")


def snapshot(panes: list[dict], logs: dict) -> list[dict]:
    return [{"pane": p["id"], "repo": os.path.basename(p["cwd"]), "status": p["status"],
             "question": pending_question(logs[p["id"]]), "last": last_text(logs[p["id"]])}
            for p in panes]


def receiver_done(last: dict, panes: list[dict], snap: list[dict]) -> bool:
    """最後のメッセージを受けた側が、そのあと【完了】を報告しているか。
    返信を求めないメッセージでも、受けた側にはまだ作業がある（例: 切り替えてよい → 切り替える）。"""
    for p, x in zip(panes, snap):
        if not belongs(p["cwd"], last.get("origin_repo", "")):
            return x["last"].lstrip("`# ").startswith("【完了】")
    return False


def tick(args, state: dict) -> dict | None:
    panes = [pane(a) for a in args.panes]
    logs = {p["id"]: read_log(p["log"]) for p in panes}
    msgs = [m for m in messages(args.thread)
            if any(belongs(p["cwd"], m.get("origin_repo", "")) for p in panes)]
    if not msgs:
        return {"event": "no_thread", "panes": snapshot(panes, logs)}
    thread = msgs[-1]["thread_id"]
    msgs = [m for m in msgs if m["thread_id"] == thread]
    state["thread"] = thread

    relayed = []
    for m in msgs:
        if m["slug"] in state["delivered"]:
            continue
        targets = [p for p in panes if not belongs(p["cwd"], m.get("origin_repo", ""))]
        if len(targets) != 1:
            continue
        t = targets[0]
        if m.get("relay") == "manual":
            state["delivered"].append(m["slug"])  # 本人が手動で中継すると選んだ thread
            continue
        to = m.get("to_pane")
        if (to and to != t["id"]) or m.get("to_repo") and not belongs(t["cwd"], m["to_repo"]):
            state["delivered"].append(m["slug"])  # このペア宛てではない（第三のセッション宛て）
            continue
        if opened(logs[t["id"]], m["slug"]):
            state["delivered"].append(m["slug"])
            continue
        if m is not msgs[-1]:
            state["delivered"].append(m["slug"])  # 古い未読は飛ばし、最新だけ渡す
            continue
        if t["status"] not in READY or pending_question(logs[t["id"]]):
            continue
        deliver(t, m["slug"])
        state["delivered"].append(m["slug"])
        relayed.append({"slug": m["slug"], "to": t["id"], "topic": m.get("topic", "")})
    if relayed:
        return {"event": "relayed", "thread": thread, "relayed": relayed, "panes": snapshot(panes, logs)}

    snap = snapshot(panes, logs)
    asking = [s for s in snap if s["question"] and s["pane"] not in state["asked"]]
    if asking:
        state["asked"] += [s["pane"] for s in asking]
        return {"event": "question", "thread": thread, "panes": snap}
    state["asked"] = [s["pane"] for s in snap if s["question"]]

    seen = state.setdefault("last", {})
    changed = [x["pane"] for x in snap if x["last"] and seen.get(x["pane"]) != x["last"]]
    for x in snap:
        seen[x["pane"]] = x["last"]
    if changed and args.progress:
        return {"event": "progress", "thread": thread, "changed": changed, "panes": snap}

    last = msgs[-1]
    if (not last.get("expects_reply") and all(p["status"] in READY for p in panes)
            and not any(s["question"] for s in snap)
            and receiver_done(last, panes, snap)):
        key = [x["last"] for x in snap]
        if state.get("finished_seen") != key:  # 同じ状態で何度も出さない（別件の【完了】で起こされ続けないため）
            state["finished_seen"] = key
            return {"event": "finished", "thread": thread, "last_topic": last.get("topic"), "panes": snap}
    return None


def notify(title: str, body: str, sound: str = "request") -> None:
    try:
        sh("herdr", "notification", "show", title, "--body", body[:200], "--sound", sound)
    except subprocess.CalledProcessError:
        pass
    print(time.strftime("%H:%M"), title, "|", body, flush=True)


def daemon(args, state: dict, save) -> int:
    """Claude を使わずに見張り続ける。本人の手が要るときだけ通知を出す。"""
    args.progress = True
    lock = os.path.join(STATE_DIR, "_".join(sorted(a.replace(":", "-") for a in args.panes)) + ".pid")
    try:
        other = int(open(lock).read().strip())
        os.kill(other, 0)
        print(f"すでに見張っている（pid {other}）", flush=True)
        return 0
    except (OSError, ValueError):
        pass
    open(lock, "w").write(str(os.getpid()))
    try:
        return _daemon_loop(args, state, save)
    finally:
        try:
            os.remove(lock)
        except OSError:
            pass


def _daemon_loop(args, state: dict, save) -> int:
    changed_at: dict[str, float] = {}
    stale_told: set[str] = set()
    end = time.time() + args.max_hours * 3600
    notify("session-bridge 見張り開始", f"{args.panes[0]} と {args.panes[1]} を見張る", "none")
    while time.time() < end:
        try:
            ev = tick(args, state)
        except (subprocess.CalledProcessError, KeyError, json.JSONDecodeError) as e:
            # ペインが閉じた・herdr が応答しない
            notify("session-bridge 見張り停止", f"ペインを読めない: {e}")
            return 1
        save()
        now = time.time()
        if ev:
            snap = {x["pane"]: x for x in ev.get("panes", [])}
            kind = ev["event"]
            if kind == "relayed":
                for r in ev["relayed"]:
                    notify("中継した", f"{r['to']} に「{r['topic']}」を開かせた", "none")
            elif kind == "question":
                for x in snap.values():
                    if x["question"]:
                        q = (x["question"]["questions"] or [{}])[0].get("question", "")
                        notify(f"{x['pane']} が質問で止まっている", q)
            elif kind == "progress":
                for pid in ev["changed"]:
                    changed_at[pid] = now
                    stale_told.discard(pid)
                    head = snap[pid]["last"].lstrip("`#> ")
                    if head.startswith(("【要判断】", "【失敗】", "【相手待ち】")):
                        notify(f"{pid} {head[:6]}", snap[pid]["last"])
            elif kind == "finished":
                notify("往復が終わったかも", f"{ev.get('last_topic', '')}。残りが済んだかペインで確かめて", "done")
        for pid in args.panes:
            changed_at.setdefault(pid, now)
            if pid in stale_told or now - changed_at[pid] < args.stale:
                continue
            p = pane(pid)
            if p["status"] != "working":
                stale_told.add(pid)
                notify(f"{pid} が {args.stale // 60} 分動いていない",
                       "待っているジョブが失敗していないか、ペインを見て")
        time.sleep(args.interval)
    notify("session-bridge 見張り終了", f"{args.max_hours} 時間たったので止めた", "none")
    return 0


def find_panes(repo: str, exclude: str | None, slug: str | None) -> list[dict]:
    """repo で動いている Claude のペインを返す（worktree・サブディレクトリも含む）。
    slug を渡すと、会話ログにその slug が出てくるペイン（そのメッセージを出した・開いた側）だけに絞る。"""
    panes = json.loads(sh("herdr", "pane", "list"))["result"]["panes"]
    hits = [{"pane": p["pane_id"], "cwd": p.get("cwd", ""), "status": p.get("agent_status")}
            for p in panes
            if p.get("agent") == "claude" and p["pane_id"] != exclude and belongs(p.get("cwd", ""), repo)]
    if slug:
        def mentions(pid: str) -> bool:
            log = pane(pid)["log"]
            return bool(log) and slug in open(log, encoding="utf-8", errors="ignore").read()
        narrowed = [h for h in hits if mentions(h["pane"])]
        return narrowed or hits
    return hits


def main() -> int:
    if len(sys.argv) > 1 and sys.argv[1] == "find-pane":
        fp = argparse.ArgumentParser(prog="relay.py find-pane")
        fp.add_argument("repo", help="相手のリポジトリの絶対パス")
        fp.add_argument("--exclude", help="除くペイン（自分）")
        fp.add_argument("--slug", help="このメッセージを扱ったペインに絞る（reply の親 slug）")
        a = fp.parse_args(sys.argv[2:])
        if not os.path.isabs(a.repo):
            fp.error("repo は絶対パス")
        print(json.dumps(find_panes(a.repo, a.exclude, a.slug), ensure_ascii=False))
        return 0
    ap = argparse.ArgumentParser()
    ap.add_argument("panes", nargs=2, help="herdr のペイン id を 2 つ")
    ap.add_argument("--thread", help="session-bridge の thread_id（省略時は 2 つのリポジトリの最新）")
    ap.add_argument("--interval", type=int, default=20, help="見張る間隔（秒、5〜600）")
    ap.add_argument("--heartbeat", type=int, default=900, help="何も起きなくても報告する間隔（秒、60〜3600）")
    ap.add_argument("--progress", action="store_true", help="どちらかのペインの最後の報告が変わるたびに終わって知らせる")
    ap.add_argument("--daemon", action="store_true", help="Claude を使わずに見張り続け、本人の手が要るときだけ通知する")
    ap.add_argument("--stale", type=int, default=1800, help="--daemon: この秒数動かないペインを知らせる（300〜7200）")
    ap.add_argument("--max-hours", type=int, default=12, help="--daemon: この時間で止まる（1〜24）")
    ap.add_argument("--once", action="store_true", help="1 回だけ見て、状態を出して終わる")
    ap.add_argument("--answer", metavar="PANE", help="このペインの質問に答える（--choice か --text と使う）")
    ap.add_argument("--choice", type=int, help="選択肢の番号（1 始まり）")
    ap.add_argument("--text", help="選択肢に無い答え（自由記述）")
    args = ap.parse_args()
    if args.answer:
        if args.answer not in args.panes:
            ap.error("--answer のペインは見張っている 2 つのどちらか")
        if (args.choice is None) == (args.text is None):
            ap.error("--choice と --text のどちらか 1 つ")
        if args.text is not None and not args.text.strip():
            ap.error("--text が空")
        print(json.dumps(answer(args.answer, args.choice, args.text), ensure_ascii=False))
        return 0
    if not 5 <= args.interval <= 600 or not 60 <= args.heartbeat <= 3600:
        ap.error("--interval は 5〜600、--heartbeat は 60〜3600")
    if args.panes[0] == args.panes[1]:
        ap.error("同じペインを 2 つ渡している")
    if not 300 <= args.stale <= 7200 or not 1 <= args.max_hours <= 24:
        ap.error("--stale は 300〜7200、--max-hours は 1〜24")

    os.makedirs(STATE_DIR, mode=0o700, exist_ok=True)
    key = "_".join(sorted(a.replace(":", "-") for a in args.panes))
    state_path = os.path.join(STATE_DIR, f"{key}.json")
    try:
        state = json.load(open(state_path, encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        state = {}
    state.setdefault("delivered", [])
    state.setdefault("asked", [])

    def save() -> None:
        json.dump(state, open(state_path, "w", encoding="utf-8"), ensure_ascii=False)

    if args.daemon:
        return daemon(args, state, save)

    start = time.time()
    try:
        while True:
            ev = tick(args, state)
            if ev is None and (args.once or time.time() - start >= args.heartbeat):
                panes = [pane(a) for a in args.panes]
                ev = {"event": "status" if args.once else "heartbeat", "thread": state.get("thread"),
                      "panes": snapshot(panes, {p["id"]: read_log(p["log"]) for p in panes})}
            if ev:
                print(json.dumps(ev, ensure_ascii=False, indent=1))
                return 0
            time.sleep(args.interval)
    finally:
        if not args.once:  # 状態を見るだけの呼び出しで「報告済み」を残さない
            json.dump(state, open(state_path, "w", encoding="utf-8"), ensure_ascii=False)


if __name__ == "__main__":
    sys.exit(main())
