---
name: session-bridge
description: 別プロセス・別リポジトリで動いている Claude Code セッションに、現在の文脈を見せたい、依頼・質問・回答・作業結果を引き継ぎたい、cross-repo handoff や継続的な session context の往復が必要なときに使う。herdr の上では、公開したメッセージを相手のペインで自動で開かせ、往復のあいだ Claude を使わない常駐の見張りが中継を続け、本人の手が要るときだけ通知する。同一リポジトリの別 worktree には使わない。
argument-hint: "（引数なし＝共有を始める） | share <topic> [--to <ペイン id>] | open <slug> | reply <slug> [topic] | list"
user-invocable: true
---

# Session Bridge

## 概要
同一マシン・同一ユーザー上の別リポジトリ間で、`~/.local/state/session-bridge/` を介して文脈を往復させる。各共有は上書きしない immutable message として発行し、`thread_id` と `parent_slug` で会話を継続する。初回の `share` だけで終了せず、相手に渡す情報が後から生じた時点で `reply` する。

- **送る側**（repo A）: `/session-bridge`（引数なし。`share` と同じで、topic は今の作業から作る）または `/session-bridge share <topic>`
- **受け取る側**（repo B、別 repo 可）: `/session-bridge open <slug>`
- **受信後に相手へ返す側**: `/session-bridge reply <受信slug> [topic]`

## ルーティング
- **別 repo・同一マシン**: このスキルを使う。
- **同一 repo（別 worktree を含む）**: `handover` + `continue` を使う。`continue` が worktree を探索するため、このスキルは使わない。
- **pipeline の resume**: `handover` + `continue` を使う。
- **別マシン**: git push または承認済み Artifact を使う。このスキルの対象外。
- **密結合な共同作業には向かない**: 中継は自動でも、意図・判断はメッセージで遅れて伝わる。共有 branch/worktree の同時編集、順序依存の本番操作（write→検証→purge 等）を2セッションで分担する作業では、**1セッションが両 repo 分を担う単一ドライバー**を推奨する。2セッションで同じ worktree/branch を同時編集しないこと（コードは git で暗黙に伝播し、意図・判断はメッセージで遅延伝播するため必ず食い違う）。

## メッセージ形式
```
~/.local/state/session-bridge/<slug>/
  project-state.json   # handover と同一スキーマのスナップショット
  brief.md             # project-state.json から生成した人間可読ビュー
  meta.json            # bridge_version, message_type, thread_id, parent_slug, expects_reply, topic, request, origin_repo, origin_branch, created_at
```

## 全コマンド共通: 自動掃除
`share` / `open` / `reply` / `list` の開始時に、base directory が無ければ `mkdir -p -m 0700 ~/.local/state/session-bridge` で作る。続けて以下をユーザー確認なしで best-effort 実行する。削除対象は `~/.local/state/session-bridge/` 直下の1階層だけとし、base directory 自体や配下を再帰探索して対象を広げない。

1. 通常 message:
   - 名前が `^[a-z0-9][a-z0-9-]{0,79}$` を満たす実ディレクトリだけを候補にする。ディレクトリまたは3ファイルが symlink なら削除せず警告する。
   - `meta.json` が妥当で、`created_at` から現在までが168時間以上ならディレクトリごと削除する。日時が欠落・不正・未来なら削除せず警告する。mtime へフォールバックしない。
2. 一時 message:
   - `.tmp-<slug>` 形式の実ディレクトリで、directory mtime から24時間以上経過したものを異常終了の残骸として削除する。
   - symlink、名前が不正、日時が未来または判定不能なものは削除せず警告する。
3. `open <slug>` / `reply <slug>` の対象 slug は、そのコマンド中は古くても削除対象から除外する。
4. 各候補を独立して処理し、1件の失敗で掃除全体を中断しない。削除成功後は `自動削除: <slug>（経過時間）`、失敗・スキップ時は対象と理由をユーザーへ通知してから本来のコマンドを続行する。削除対象がなければ通知しない。

## 中継の形を選ぶ（share の最初）
引数なしの `/session-bridge` は `share` として扱う。share を始めたら、メッセージを書く前に `AskUserQuestion` を 1 回呼ぶ（header: `中継`）。質問は「相手のセッションとのやり取りを、どう中継しますか？」。選択肢:

1. 自動で見張る（推奨） — 相手のペインを常駐の見張りが見続け、メッセージを双方に自動で開かせる。質問・判断の依頼・失敗・30 分の無変化のときだけ通知する。Claude のトークンは増えない
2. 手動 — 受信コマンドを見せるだけ。相手のタブで `/session-bridge open` を本人が打つ

選んだ形を `meta.json` の `relay`（`auto` か `manual`）に書く。reply は親の `relay` を引き継ぎ、聞き直さない。親に `relay` が無い（古いメッセージ）ときだけ、reply でも同じ質問をする。herdr の外（環境変数 `HERDR_PANE_ID` が無い）では聞かずに `manual` にする。

## 公開後の配達（share / reply 共通）
`relay: auto` なら、公開したメッセージを相手のペインで自動で開かせる。`relay: manual` なら手順 4 だけを行う。

1. 相手のペインを決める（環境変数 `HERDR_PANE_ID` が無い＝herdr の外なら、手順 4 の手動に回る）:
   - share: 引数 `--to <ペイン id>` があればそれ。無ければ相手のリポジトリを本人に聞き、`python3 ~/.claude/skills/session-bridge/relay.py find-pane <相手の repo の絶対パス> --exclude "$HERDR_PANE_ID"` の候補から選ぶ
   - reply: 親の `meta.json` の `origin_repo` を相手のリポジトリとし、`relay.py find-pane <origin_repo> --exclude "$HERDR_PANE_ID" --slug <親 slug>` で絞る（親を出したペインが残る）
   - 候補が 1 つならそれ。2 つ以上なら、ペイン id・cwd・状態を表にして `AskUserQuestion` で選んでもらう。0 なら手順 4
2. 常駐の見張りを起動する。Bash の `run_in_background: true` で:

   ```bash
   python3 ~/.claude/skills/session-bridge/relay.py "$HERDR_PANE_ID" <相手のペイン> --daemon
   ```

   - 見張りは、相手のペインが待機中になりしだい `/session-bridge open <slug>` を打ち込む。作業中・質問で止まっているペインには打たない
   - 同じペアの見張りがすでに動いていれば、新しい方は「すでに見張っている」と出してすぐ終わる。動いている方が新しいメッセージも配る
   - 以後の往復（相手の reply もこちらへ）を、見張りが配り続ける。質問・【要判断】・【失敗】・【相手待ち】・30 分の無変化・往復の終わりらしき【完了】・ペインが読めない、のときに herdr の通知を出す。12 時間で止まる
   - シェルの `&`・`nohup` では起動しない（この環境では書き出しが失敗する）
3. 本人への出力は 1 行にする: `配達: [<相手のタブ名>](herdr-tab://<workspace>/<tab>)（<repo>）で自動で開く。見張りを起動した`（タブ名は `herdr tab list` で取り、ペインの属するタブの tab_id の `:` を `/` に替える）。thread_id を添える
4. 手動に回るとき（herdr の外・相手のペインが無い・本人が選ばなかった）は、受信コマンドを見せる:
   1. **受信コマンド**を macOS ならクリップボードへコピーする: `printf '%s' "/session-bridge open <slug>" | pbcopy`（`pbcopy` 不在ならスキップ）。
   2. 次を出力する:
      - `受信: /session-bridge open <slug>`（コピー成功時は「クリップボードにコピー済み。相手セッションで Cmd+V」を添える）
      - `expects_reply: true` のときのみ、返信手段も示す: `返信: /session-bridge reply <slug> [topic]`（相手はこのメッセージを親にして返す）
      - 送信先の `origin repo/branch` と `thread_id` を1行で併記する。
   3. `expects_reply: false`（一方向の共有・返信不要）のときは受信コマンドのみ出し、返信行は出さない。

見張りが終わる（12 時間・ペインが読めない）と、起動したセッションが呼び戻される。出力の最後の数行を 1〜2 行で報告する。

## share（送る側）
**REQUIRED SUB-SKILL:** Use `handover` for the schema and brief generation rules. `.agents/` には書かず、生成結果だけを一時ディレクトリへ保存する。

1. `<topic>` は表示用テキストとして扱い、パスには直接使わない。省略時は現在のタスクから短い topic を生成する。
2. slug を `<topic-kebab>-<YYYYMMDD-HHMMSS>-<hex16>` で生成する。最終結果が `^[a-z0-9][a-z0-9-]{0,79}$` を満たすことを検証する。満たさない場合は `session-<timestamp>-<hex16>` を使う。
3. 既存 slug は上書きしない。衝突、または一時ディレクトリの排他的作成に失敗した場合は slug 全体を再生成する。
4. `~/.local/state/session-bridge/.tmp-<slug>/` を排他的に mode `0700` で作り、以下をすべて書く:
   - `project-state.json`: `handover` version 5 スキーマ。パスは絶対パスにし、受信側への依頼・確定事実・`next_action` を本文だけで理解できるようにする。
   - `brief.md`: `project-state.json` から生成する。未コミット参照物は、別 repo から参照不能であることと必要な要点を明記する。
   - `meta.json`: `bridge_version: 2`, `message_type: "request"`, `thread_id: <新規slug>`, `parent_slug: null`, `expects_reply`, `topic`, `request`, `origin_repo`, `origin_branch`, `created_at`、`relay`（「中継の形を選ぶ」の答え）、宛先の `to_repo`（相手の repo の絶対パス）と、herdr の上なら `to_pane`。宛先は公開の前に「公開後の配達」の手順 1 で決める。見張りは宛先が違うペインには配らない（同じ thread に第三のセッションが入るとき、誤配を防ぐ）。`request` は受信側にしてほしいことを1〜3文で記述する。`expects_reply` は作業結果・回答を戻してほしい場合は `true`、一方向の情報共有なら `false` とし、不明なら公開前にユーザーへ確認する。
5. 3ファイルを再読してJSON妥当性と必須フィールドを検証し、既知のPII・secretをレビューして除去する。自動検出だけで完全性を保証しない。問題があれば一時ディレクトリを削除して終了する。
6. 一時ディレクトリを、既存パスを置換しない排他的な atomic rename で `~/.local/state/session-bridge/<slug>/` へ公開する。競合なら一時ディレクトリを削除し、slug 生成から再試行する。公開後の3ファイルは変更せず、更新時は新しい message を発行する。
7. 「公開後の配達（share / reply 共通）」に従って相手のペインで開かせる。

## open（受け取る側）
1. `<slug>` が `^[a-z0-9][a-z0-9-]{0,79}$` を満たすことを確認する。不正なら読み込まない。
2. 解決後のパスが `~/.local/state/session-bridge/` 直下であること、ディレクトリと3ファイルが symlink ではない通常ファイルであることを確認する。
3. `meta.json` の `bridge_version` と必須フィールド、`project-state.json` の version 5・status・active_tasks を検証する。version 1 は legacy root message として読み、`thread_id: <slug>`, `parent_slug: null`, `message_type: "request"` とみなす。`expects_reply` は不明として、作業開始前にユーザーへ確認する。不正・欠落・書き込み途中なら作業せず報告する。
4. origin repo/branch、作成日時、topic、request、message type、返信要否、未完了タスク、`next_action`、blocker、未コミット参照物を提示する。あわせて、このメッセージへ返す手段を提示する:
   - `printf '%s' "/session-bridge reply <slug>" | pbcopy` で **返信コマンドをクリップボードへコピー**する（macOS 前提。`pbcopy` 不在ならスキップ）。
   - コピー成功時は「返信コマンド `/session-bridge reply <slug>` をクリップボードにコピーしました。返信するにはこのセッションで Cmd+V」と伝えたうえで、`返信: /session-bridge reply <slug> [topic]` を提示する。失敗時はコマンド全文をそのまま提示する。
   - `expects_reply: true` の場合は「このメッセージは返信が必要です」と添える。
5. 受信側 repo の git 履歴で origin の `commit_sha` やパスを検証しない。pipeline の自動 resume、worktree 切り替え、project-state の更新も行わない。
6. `<slug>` をこの作業の返信先として保持する。作業開始前にユーザー承認を得て、承認後は共有内容を入力資料として受信側 repo の規約に従って作業する。
7. 作業中・作業終了時に「返信が必要になる条件」を判定し、該当する場合は通常チャットで相手への伝言をユーザーに委ねず、最終報告より先に `/session-bridge reply <slug>` を実行する。

## reply（継続メッセージ）
`reply` は受信済みメッセージに対する質問・回答・進捗・結果を、同じ thread の新しい immutable message として相手へ返す。

1. `<slug>` を `open` と同じ規則で検証し、その `meta.json` を読む。
2. 新しい slug と3ファイルを `share` と同じ安全な手順で生成する。ただし `meta.json` は以下とする:
   - `bridge_version: 2`
   - `thread_id`: 親が version 2 なら親の `thread_id`、version 1 なら親の `<slug>`
   - `parent_slug`: `<slug>`
   - `message_type`: `question | answer | update | result` から内容に合う値
   - `relay`: 親の値を引き継ぐ
   - `to_repo`・`to_pane`: 宛先。親の送り手に返すなら親の `origin_repo` と、そのペイン。別のリポジトリ宛てなら、そのリポジトリとペイン
   - `expects_reply`: `question` は `true`、`result` は原則 `false`。`answer` は相手の作業結果を待つ場合のみ `true`、回答だけで完結するなら `false`。`update` は具体的な返答・対応を求める場合のみ `true`。不明なら公開前にユーザーへ確認する
3. `request` には、相手に知ってほしい情報と次にしてほしいことを自己完結する1〜3文で書く。単に「前の続き」「相手に伝えて」だけにしない。
4. 公開後、「公開後の配達（share / reply 共通）」に従って相手のペインで開かせる。

## 本人の番になったら選択肢で知らせる
往復の途中で、次の一手が本人の判断・承認になったら（相手の返事を受けて、戻せない操作・外向き操作・方針の判断が要るとき）、文章で書いて止まるだけにしない。

1. `herdr notification show "<見出し>" --body "<何を決めてほしいか 1 文>" --sound request` で通知する（herdr の外では省く）
2. 同じターンで `AskUserQuestion` を呼び、決めてほしいことを選択肢で出す。推奨を先頭にし「（推奨）」を付ける。質問の文だけで、相手から何が届き、何を決めるのかが分かるようにする（相手のセッション名・届いた内容の要点・選ぶと何が起きるか）
3. 相手のセッションの側でも本人の判断が要るときは、その旨と、どのタブで何と返せばよいかを選択肢の説明か報告に書く。報告ではタブを番号でなくタブ名のリンク `[<タブ名>](herdr-tab://<workspace>/<tab>)` にし、押せば移動できるようにする

「相手待ち」「本人待ち」を文章だけで書いて終えると、本人はやり取りが進んで自分の番になったことに気づけない。

## 返信が必要になる条件
`open` 後は1回の受け取りで関係を終了したとみなさない。次のいずれかが生じた時点で `reply` する:

- 相手に確認しないと作業を続けられない、または判断が変わり得る質問がある。
- 相手が知るべき制約・訂正・設計判断・次のアクションが判明した。
- 相手から求められた回答、成果物、調査結果、完了報告が揃った。
- ユーザーが「相手に共有して」「別セッションへ渡して」「session-bridge で返して」と依頼した。

タイミングは、質問なら作業を止める必要が確定した直後、回答なら回答内容が確定した直後、結果・更新なら内容が確定した最終報告の直前とする。返信先は、この作業で最後に `open` した関連メッセージを使う。複数 thread がある場合は推測せずユーザーに確認する。

次の場合は `reply` しない:

- 相手に渡す新情報がなく、`expects_reply: false` の依頼を処理しただけ。
- ローカルセッション内だけの途中経過・独り言・未検証の推測。
- 「受け取りました」「了解しました」だけの acknowledgement。`expects_reply` は実質的な回答・対応を求める印であり、受領確認の往復には使わない。

「相手はこうするべき」「相手に伝えてください」と通常チャットに書くだけで終了してはならない。その内容が相手の行動や判断に必要なら、必ず `reply` message を発行する。

## 協調の食い違いを防ぐ（ターンの所在）
非同期メッセージのため、放置すると「両者が同時に相手待ち」のデッドロックや、未読依頼の見落とし、分担のドリフトが起きる。以下を必須とする。

- **ターンを明示する**: すべての `request` / `next_action` に「次に動くのは誰か（相手 / 自分）」と「その単一の次アクション」を1行で書く。曖昧な共有で終えない。`expects_reply: true`＝「次は相手のターン」、`false`＝「相手の対応を要さない」を意味として一貫させる。
- **「相手待ち」と宣言する前に受信箱を確認する**: 自分のターンが終わったと判断する前に必ず `list` を実行し、自分の thread に未処理の inbound（自分の対応を要する未 open / open 済みメッセージ）が無いことを確かめる。未読の依頼を見落として「相手待ち」と誤宣言しないこと。ユーザーへ「相手待ち」と報告する前にも同様に確認する。
- **単一の権威ある計画を共有する**: 多段・順序依存（本番 write → 検証 → purge 等）の作業は、担当・対象・順序を1つの計画（例: thread root か固定メッセージ）に固定し、変更はメッセージで宣言してから反映する。各 AI が相手の分担を推測して先回りしない。
- **前提が変わる発見は即 reply**: 「既存データの年度」「書込先が dev か prod か」等の前提が実測で覆ったら、作業を止めて即 `reply` し、相手の想定とのズレを解消してから進む。

## list
- `/session-bridge list` → 共通の自動掃除後、残っている slug を `meta.json`（topic/created_at/origin/thread_id/message_type）付きで一覧。
- `.tmp-*` は一覧から除外する。24時間以上前の残骸は共通の自動掃除で削除・通知済みとする。

## Quick Reference
| 目的 | コマンド |
|------|----------|
| 現在の文脈を相手へ（最初に自動か手動かを選ぶ） | `/session-bridge`（または `share <topic>`） |
| 別セッション（別 repo 可）で受け取る | `/session-bridge open <slug>` |
| 受信後に質問・回答・結果を返す | `/session-bridge reply <slug> [topic]` |
| 共有中の slug 一覧 | `/session-bridge list` |
| 2 つのペインの今の状態 | `python3 ~/.claude/skills/session-bridge/relay.py <ペイン> <ペイン> --once` |
| 同一 repo・別 worktree の再開 | → `handover` + `continue` |
| 別マシンへ | → git push / Artifact 公開 (URL) |

## よくある失敗
- **topic をパスに直接使う**: path traversal と衝突の原因になる。必ず生成・検証済み slug を使う。
- **既存 slug を更新する**: 受信中の内容が変わる。更新ではなく新しい message を発行する。
- **open 後に通常チャットだけで伝言する**: 相手セッションには届かない。必要性が確定した時点で `reply` を発行し、新しい slug を案内する。
- **無関係な最新 slug に reply する**: thread を混線させる。作業の起点になった受信 slug を親にする。
- **古い message を確認待ちで残す**: 168時間以上の message と24時間以上の一時 message は各コマンド開始時に自動削除する。削除前のユーザー確認は行わず、結果だけ通知する。
- **repo 相対パスや git 参照だけを書く**: 別 repo では解決できない。依頼・確定事実・必要なコード要点を本文に自己完結させる。
- **PII・secret を置く**: ローカルでも共有前に除去する。外部 Artifact には明示的な承認なしで転送しない。
- **受信箱を確認せず「相手待ち」と宣言する**: 自分のターン終了前に `list` で未処理 inbound を確認する。両者同時「相手待ち」デッドロックの主因。
- **ターンの所在を書かない**: 次に誰が何をするかを毎メッセージに明記しないと、入れ違い・重複作業・分担ドリフトになる。
- **共有 worktree/branch を2セッションで同時編集する**: コードが git で暗黙伝播し意図がメッセージで遅延伝播するため食い違う。密結合作業は単一ドライバーにする（ルーティング参照）。
