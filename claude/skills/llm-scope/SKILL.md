---
name: llm-scope
description: 手元の local LLM（llama-server）の動き（段階・語/秒・重みの流れ・コアとアプリの内訳・電力・メモリ）を見る画面を開きたいとき、止めたいときに使う。「llm-scope を開いて」「local LLM の動きを見たい」で使う。
---

# llm-scope

## 開く

```bash
python3 /Users/snakashima/develop/aiTaskForce/aitf-local-llm/tools/llm-scope/scope.py --daemon
```

- 動いていなければ切り離して起動し、ブラウザで http://127.0.0.1:8766/ を開く。動いていれば開くだけ
- Claude のセッションを閉じても画面は動き続ける
- 別の llama-server を見るときは `--target http://127.0.0.1:<番号>` を足す。鍵が要れば、引数でなく環境変数 `LLM_SCOPE_API_KEY` で渡す（引数は ps に見える）。鍵は会話や報告に書かない
- 終わったら URL だけを報告する

## 止める

```bash
python3 /Users/snakashima/develop/aiTaskForce/aitf-local-llm/tools/llm-scope/scope.py --stop
```

## うまくいかないとき

- 「不明」と出る: llama-server に届かないか、`--no-slots` で起動されている。`~/.local/state/llm-scope/scope.log` を読んで原因を伝える
- 番号が使われていると出る: 8766 を別のプログラムが使っている。`--port` で別の番号にする
- scope.py が無い: aitf-local-llm の main に tools/llm-scope が入っていない。`git -C /Users/snakashima/develop/aiTaskForce/aitf-local-llm pull` が要るかを本人に聞く
