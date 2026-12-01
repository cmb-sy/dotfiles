---
name: m365-inbox
description: >-
  Teams で昨日・今日に自分宛てに来た依頼やメンションを拾い、番号で選んで GitHub issue にしたいときに使う。
  1 対 1・グループのチャットと自分の名前を含むチャネル投稿を集め、自分の発言と一覧に出したことのある投稿を除いて
  番号つきで並べ、選んだものを github-issues の作成の流れ（新規・既存の更新・タスク追加・サブ issue）へ 1 件ずつ渡す。
  メールは見ない。一覧と issue に人の名前を出さない。
argument-hint: "（引数なし）"
user-invocable: true
---

Teams の自分宛ての投稿から issue にするものを選び、github-issues の create へ渡す。

## 手順

### 1. 自分を特定する

`mcp__claude_ai_Microsoft_365__get_me` で自分の `mail` を得る。以降の「自分」はこの mail で判定する。

### 2. 投稿を集める

`mcp__claude_ai_Microsoft_365__chat_message_search` を次の 2 種で呼ぶ。どちらも `afterDateTime` は昨日（日本時間の 00:00）、1 回 25 件で、`nextOffset` が返らなくなるまでページを送って全件を取る。

| 種類 | 条件 |
|---|---|
| チャット | `recipient` に自分の mail（1 対 1・グループのチャット） |
| チャネル | query `中島`（チャネル投稿でのメンション・名指し） |

### 3. 除く

1. 送り手が自分の投稿を除く
2. 送り手の mail のドメインが自分と違う投稿（会議の Facilitator などのボット）を除く
3. 同じ id は 1 件にまとめる
4. 残った id を JSON 配列にして `python3 ~/.claude/skills/m365-inbox/seen.py filter` の stdin に渡し、出てきた id だけを残す

残りが 0 件なら「新しい候補なし」と伝えて終える。このとき `seen.py add` は呼ばない。

### 4. 一覧を出す

番号つきで、古い順に 1 行 1 件で出す。

```
1. 11/30 17:05［チャット名かチャネル名］要約（40 字以内）
```

- 時刻は日本時間
- 送り手の名前は出さない。要約の中の人名は `***` に伏せる
- 検索結果にチャット名は無い。`chatId` を `mcp__claude_ai_Microsoft_365__teams_list_chats` の一覧（`topic`）と突き合わせて名前にする。見つからない・`topic` が空のときは、会議のチャットは `［会議チャット］`、それ以外は `［個別チャット］` と書く

一覧を出したら、一覧に出した全件の id を `python3 ~/.claude/skills/m365-inbox/seen.py add` の stdin に渡して記録する。選ばれなかったものも次回は出さない。

### 5. 選ばせる

issue にする番号を本人に返してもらう（例: `1,3`）。`なし` なら終える。範囲外の番号は無視せず、正しい番号を聞き直す。

### 6. github-issues へ渡す

選んだ各件について:

1. `mcp__claude_ai_Microsoft_365__read_resource` で本文を読む
2. 本文から自分のやることを 1 項目にまとめ、github-issues の create を「議事録から」と同じ候補として渡す（Step 0b の 5 から。1 件ずつ回す）
3. 出典行は `出典: Teams（{YYYY-MM-DD}）`。投稿の本文・人の名前は issue に転記しない

GitHub への書き込みは github-issues の決まりどおり、草案を見せて承認を得てから行う。

## 取得済みの記録

- 置き場所: `~/.local/state/m365-inbox/seen.json`（`M365_INBOX_SEEN` で上書き可）
- 形: `{"ids": {"<id>": <記録した epoch 秒>}}`。30 日より古い記録は `add` のときに消える
- 壊れていれば空として扱い、stderr に 1 行警告を出す。過去の候補がもう一度並ぶだけなので、そのまま進めてよい
- 一覧をやり直したいときはファイルを消す
