---
name: meeting-issues
description: >-
  Teams 会議の文字起こしから自分のやることを拾って GitHub issue にしたいときに使う。
  最近の Teams 会議を選択肢（複数選択可）で出し、選んだ会議の文字起こしを M365 コネクタで読み、
  発言者ごとに短くしてから github-issues の「議事録から」の流れ（候補を選ぶ → 1 件ずつ草案 → 承認 → 作成）へ渡す。
  期間は既定で過去 1 日、日数を指定されたらそれに従う。一覧と issue に他の人の名前を出さない。
argument-hint: "[日数]"
user-invocable: true
---

Teams 会議の文字起こしから issue にするものを選び、github-issues の create へ渡す。

## 手順

### 1. 自分と期間を決める

- `mcp__claude_ai_Microsoft_365__get_me` で自分の表示名と mail を得る。文字起こしの話者のうち自分を見分けるのに使う
- 期間は、引数や依頼文に日数があればそれ、無ければ 1 日。今から日数分さかのぼった時刻を始まりにする

### 2. 会議を探す

`mcp__claude_ai_Microsoft_365__outlook_calendar_search` を `query: "*"`、`afterDateTime` に期間の始まり、`beforeDateTime` に今、`order: "newest"`、`limit: 25` で呼び、`nextOffset` が返らなくなるまでページを送る。次の会議だけを残す。

- 場所か本文に Teams の参加 URL がある（`Microsoft Teams` を含む）
- `isCancelled` が false で、件名が「キャンセル済み」で始まらない
- 終了時刻が過ぎている

時刻は返る `timeZone`（UTC のことがある）から日本時間に直して扱う。0 件なら「期間内に Teams 会議なし」と伝えて終える。

### 3. 選ばせる

`AskUserQuestion` を 1 回呼ぶ。新しい順に 4 件ずつ 1 問にし、最大 4 問（16 件）。各問は `multiSelect: true`、header は `会議1`〜`会議4`。

- label: 件名（長ければ詰める）
- description: `MM/DD HH:MM–HH:MM（開催）` か `（出席）`（`isOrganizer` で分ける）

17 件以上あれば、質問文に「ほか n 件は出していない。日数を短くするか、件名で絞って実行し直す」と添える。1 件も選ばれなければ終える。

### 4. 文字起こしを読む

選んだ会議ごとに:

1. 予定の URI を `mcp__claude_ai_Microsoft_365__read_resource` で読み、`meetingTranscriptUrl` を得る。無ければ「文字起こしなし」として次の会議へ
2. 繰り返しの会議（`recurrence` か `seriesMasterId` がある）は、その回の開始・終了を `?start={iso}&end={iso}` で URL に付ける
3. その URL を `read_resource` で読む。返りが大きすぎてファイルに保存されたときは、そのパスを次へ渡す。会話に収まったときも、返った JSON をスクラッチパッドのファイルに書いて次へ渡す（原文のまま候補を拾わない。必ず 4 を通す）
4. `python3 ~/.claude/skills/meeting-issues/compact.py <ファイル>` で `HH:MM 話者: 発言` の形に縮め、それを読む。exit 2（空・読めない形）なら「文字起こしなし」として次の会議へ

文字起こしの原文と縮めたものはスクラッチパッドにだけ置き、リポジトリや vault に書かない。

### 5. github-issues へ渡す

縮めた文字起こしを議事録として、github-issues の create を Step 0b の 2（候補化）から始める。会議ごとに候補を作り、すべての会議の候補をまとめて 1 回選ばせる。

- 自分が引き受けた・頼まれた・持ち帰った項目を候補にする。話者が自分の表示名の発言と、自分の名前を呼んだ依頼を手がかりにする
- 候補の一覧に他の人の名前を出さない。必要なら `***` に伏せる
- AITF の issue は 3 段（プロジェクトIssue（theme ラベル）→ 目標Issue → 作業Issue）で、定義は AITF の wiki「タスク管理」（`https://github.com/Resily/AITF/wiki/タスク管理`）に従う。関係する issue を探すときは、その issue がどの段かを `labels`（theme）と `parent`（GraphQL の `parent`）で確かめ、詳細に段を書く。候補は原則として目標Issue の下の作業Issue（作業するリポジトリに置く）か、既存の作業Issue への追記にする。プロジェクトIssue に直接ぶら下げない。プロジェクトに合う目標Issue が無く、終わりの条件と期限を書けるなら、目標Issue（`Resily/AITF` に置く）を新しく作る案を出す。書けないなら、プロジェクトIssue の「やりたいこと」に 1 行足す案を出す。どのプロジェクトにも属さないものは「その他」（AITF#40）の直下に作業Issue として置く
- 候補ごとに、関係する open issue を探して description に `関連: {repo}#{番号}` と添える（`gh search issues --owner Resily --state open --involves @me` を題と内容で照らす）
- 選ばれた候補ごとに、作り始める前に扱いを聞く。関連する issue があれば、先にその issue の詳細を出す: 題・URL・状態・期間や担当（本文にあれば）・本文の要点（概要とやりたいことを表で）・いまの子 issue（`subIssues`）・この候補との関係を 1〜2 行。そのうえで、選択肢の UI は使わず、文で「既存に追記／既存を更新／既存のサブ issue にする／新しく作る」のどれにするかを、推奨と理由を添えて尋ね、答えを待つ。関連が無ければ聞かずに新しく作る
- 新しく作る候補（関連が無いものと「新しく作る」を選ばれたもの）は、親の候補を表で 6 件以上出して選ばせる。open な theme（`gh issue list --repo Resily/AITF --label theme`）と goal（`--label goal`）、関係しそうなリポジトリの目標Issue をすべて洗い出し、列は「親の候補（番号・題・段）」「合う点」「合わない点」。推奨を 1 つ選び、先頭に置いて「（推奨）」と付ける。1〜3 件に絞って出さない
- 既存への追記・更新・サブ issue は github-issues の Step 3 の手順で行う
- 出典行は `出典: {会議名} ({YYYY-MM-DD})`
- GitHub への書き込みは github-issues の決まりどおり、1 件ずつ草案を見せて承認を得てから行う

### 6. 終わりに伝えること

- 選んだ会議ごとに: 読めた／文字起こしなし
- 作った issue の link、スキップした候補の数
