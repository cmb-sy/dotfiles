---
name: eod
description: >-
  1 日の作業を締めたいとき（終業時・日報作成時）に使うオーケストレータ。
  今日の成果の生成（Slack・GitHub・セッションから） → 翌日デイリーの作成と未完了の行の引き継ぎ → Obsidian vault の commit/push を、途中で何も尋ねずに実行し、
  保存を終えた後に、ローカル設定で決めた締めの skill（工数の記入など）へ進む。
  GitHub issue との紐付け（--issues）と、dxp-sync・aitf-sync の画面（--sync）は、付けたときだけ行う。
  その日の締めが止まって成果が空のまま日をまたいだときは、前の平日の成果だけを後追いで作れる（--catch-up）。
argument-hint: "[--issues] [--sync] [--no-after] [--catch-up [YYYY-MM-DD]] [--exclude <キーワード>...]"
user-invocable: true
---

その日の作業を1コマンドで締める。

```
Step 1 今日の成果 → Step 2 翌日デイリー → Step 3 引き継ぎ → Step 4 commit・push → Step 5 締めの skill
                                            └ --issues: issue の紐付け
                                            └ --sync: dxp-sync・aitf-sync の画面
```

**オプションを付けない実行では、Step 4 まで何も尋ねない。** 途中のステップが失敗しても止めずに Step 4 まで進み、理由を完了報告に書く。質問が出るのは、保存を終えた後の Step 5 だけ。

## Options

| Option | 効果 |
|--------|------|
| `--issues` | 翌日のタスク行を GitHub issue と紐付ける。確認の質問が出る |
| `--sync` | dxp-sync と aitf-sync を実行し、画面を出す。GitHub と食い違う課題があると、確認の質問が出る |
| `--exclude <キーワード>...` | 成果の対象から外すプロジェクトを足す。下記デフォルトに **合算** される（デフォルトを置き換えない） |
| `--no-after` | Step 5 の締めの skill を実行しない |
| `--catch-up [YYYY-MM-DD]` | 対象日の `## 今日の成果` だけを後追いで作る。日付を省くと前の平日。下記「後追いモード」に従う |

デフォルトで `--exclude siori --exclude generate-video --exclude shindanshi --exclude microsoft-agent-hackathon --exclude kunstSite --exclude dotfiles --exclude body-management --exclude household-accounts` を適用する。

---

## 後追いモード（`--catch-up`）

その日の /eod が使用上限やエラーで止まり、成果が空のまま日をまたいだときに使う。
**「昨日の分」「成果だけ」と頼まれたときも、このモードで動く。**

**対象日**: 引数の日付。無ければ前の平日を使う。月曜に実行すると金曜になる。

```bash
python3 $HOME/develop/obsidian/03_system/skills/workday/workday.py prev --iso
```

| ステップ | 後追いモードでの扱い |
|---|---|
| Step 1 成果 | 実施する。概要の更新（daily-log Step 6）は実施しない |
| Step 2・3 翌日の準備 | 実施しない |
| Step 4 保存 | **対象日のデイリー 1 ファイルだけ**を add してコミットし push する |
| Step 5 締めの skill | 実施しない |

`--issues` と `--sync` は、後追いモードでは無視する。
Step 4 で `add -A` を使わないのは、別のセッションや当日のデイリーの編集中の変更を巻き込まないため。コミットもパスを指定する。

```bash
git -C $HOME/develop/obsidian add -- '<対象日のパス>'
git -C $HOME/develop/obsidian commit -m "eod: <対象日> 成果の後追い" -- '<対象日のパス>'
```

### 手順

1. **対象日のデイリーを確かめる。** 無ければ `HEAD` の版を、それも無ければ git の履歴を見る。対象日のノートが翌日のノートへリネームされて消えていることがある（その日の締めが止まった夜に起きやすい）

   ```bash
   git -C $HOME/develop/obsidian show 'HEAD:<対象日のパス>'   # 出れば、これを書き戻す
   git -C $HOME/develop/obsidian log --oneline -1 --diff-filter=D -- '<対象日のパス>'
   git -C $HOME/develop/obsidian show '<見つかったコミット>^:<対象日のパス>' > '<対象日のパス>'
   ```

   消える直前の版から復元する。翌日のノートは書き換えない。履歴にも無ければ止めて報告する

2. **Slack・GitHub・セッションを、対象日を渡して daily-log の Step 3 の手順で集める。** Slack は `from:<@U07KEPWQAQN> on:<対象日>`。`--exclude` は通常どおり効かせる

3. **daily-log の 3-A の書式で成果を書き、`accomplishments` マーカーの中に入れる。** 材料が足りない行は `（詳細は未記録）` とし、推測で埋めない

4. **完了報告**: 対象日、復元したかどうか（したならどのコミットから）、走査したセッション数、成果の `###` 見出しの数、コミットのハッシュ

## 実行フロー

### Step 1: 今日の成果

1. **今日のデイリーが無ければ作る。** `$HOME/develop/obsidian/03_system/daily_template.md` を `$HOME/develop/obsidian/01_daily/{YYYY}年/{M}月/{D}日({曜}).md` へ複製し、完了報告に「今日のデイリーを作成」と書く。ただし、先に後追いモードの手順 1 と同じ方法で `HEAD` と git の履歴を見て、消える前の版があればそれを復元する。既にあるファイルは上書きしない。休みの日でも、/eod を実行した日の分は作る
2. 以下と等価な処理を実行する（daily-log の手順は `$HOME/develop/obsidian/03_system/skills/daily-log/SKILL.md`）

   ```
   /daily-log --session --exclude siori --exclude generate-video --exclude shindanshi --exclude microsoft-agent-hackathon --exclude kunstSite --exclude dotfiles --exclude body-management --exclude household-accounts [追加 --exclude ...]
   ```

- 追記の問いかけ（daily-log Step 4）は実施しない
- Slack・GitHub・セッションのどれかの取得に失敗しても、取得できた情報だけで成果を書き、完了報告に「取得失敗: {情報源} / {理由}」と書く
- プロジェクトの中身が変わったものは `$HOME/develop/obsidian/09_知識/プロジェクト/{PJ}/概要.md` に反映する。判定と歯止めは daily-log の Step 6 に従う

### Step 2: 翌日デイリー作成

**次の平日**（土日と祝日を除いた次の日）の日報ファイルを `03_system/daily_template.md` から複製する。金曜や祝日の前日に締めたとき、休みの日のデイリーを作らないため。

**前提**:
- テンプレート: `$HOME/develop/obsidian/03_system/daily_template.md`
- 出力先: `$HOME/develop/obsidian/01_daily/{YYYY}年/{M}月/{D}日({曜}).md`
- 命名規則: 月・日はゼロパディングなし（`5月/14日(木).md`）。曜日は日本語1文字（月火水木金土日）
- 祝日の判定: `$HOME/develop/obsidian/03_system/skills/workday/workday.py`。内閣府の「国民の祝日」の CSV（振替休日を含む）を正本にし、同じディレクトリに置いた写しを 30 日ごとに取り直す

**処理**:
1. 次の平日のデイリーの相対パスを求める。日付を自分で計算しない（`date -v+1d` は土日・祝日を飛ばさない）
   ```bash
   python3 $HOME/develop/obsidian/03_system/skills/workday/workday.py next
   # → 01_daily/2026年/10月/13日(火).md
   ```
   - 祝日の一覧が取れず手元の写しも無いときは、終了コード 1 で止まる。推測で日付を決めず、理由を完了報告に書いて Step 2・3 を見送る
   - 「{年} 年の祝日がまだ公開されていません」と出たら、その年は土日だけで判定している。完了報告に添える
2. 出力先ファイルが既に存在する場合は何もせず、完了報告に「既に存在のためスキップ」と記録する（**上書き禁止**）
3. 親ディレクトリが存在しなければ `mkdir -p` で作成する
4. `cp` でテンプレートを複製する。テンプレート内容は一切編集しない
5. 完了報告に作成したファイルのフルパスを記録する

以降のステップの「翌日」「明日」は、ここで決めた次の平日を指す。

**注意**:
- 本日の日報内「終わりのジョブ → 明日のデイリーの作成」のチェックボックスは自動で `[x]` にしないこと。手動運用の余地を残す
- テンプレートの内容（`[[]]` リンク・タグ・色タグ）は複製時点では1文字も書き換えないこと（タスクの書き込みは Step 3 が担う）

### Step 3: 未完了の行の引き継ぎ

本日のデイリーの未完了の行（`[ ]` と `[/]`）を、翌日デイリー（既に存在していた場合も対象）の同じ節へ**コピー**する。

**対象の節**: 見出しに「今日の塗り絵」か「今日やること」を含む `##` の節（色タグあり・なし両対応）。この節の外は変更しない。

| 本日の行 | 翌日の行き先 |
|---|---|
| ミニマム・フル・エクストラの行 | 同じ段 |
| `#### 明日対応` の下の行（チェック欄の無い `- 文` と、`- ` も無い文も。子の行を含めて `- [ ] 文` にする） | フルの末尾 |
| 翌日に同じ名前の段が無い行（ウェイティング・ネクストなど） | フルの末尾 |

- **コピー**であり移動ではない。本日の行は**そのまま残す**（日報はその日の記録として不変）
- `- [x]`（完了）の行と、中身が空の行は引き継がない
- コピー先では `[/]` を `[ ]` に戻し、`↩️`・`❌`・`✅ {日付}` を外す。`📤`（返事待ち）は残す
- 引き継ぐかどうかは字下げの無い親の行で決める。親を引き継ぐなら子の行もすべてコピーし、子の `[x]` と `[/]` も `[ ]` に戻す。親が `[x]` なら、子に未完了があっても引き継がない
- 上の規則で印を外すほかは、文言・リンク・字下げ・順序を原文のまま保つ
- 段の見出しは変えない。空の `- [ ]` の行があれば先に埋める。`link-inprogress-tasks` が段の見出しに依存している
- 翌日の `#### 明日対応` は空のまま残す
- **重複させない。** 親の行だけで比べ、飛ばすときは子ごと飛ばす。`[[tasks/Tasks/<stem>` を含む行は、同じリンク先が翌日の節のどこかにあれば飛ばす。ほかの行は、両方からチェック欄・印・末尾の issue リンク `（[repo#n](URL)）` を外した文で比べる
- 明日やることを問いかけない。新しく思いついたものは本人が Obsidian へ直接書く
- 引き継ぐ行が無ければ 0 件として報告し、次へ進む

#### `--issues` を付けたとき: GitHub issue との照合

対象は、翌日デイリーにある issue リンクを持たないタスク行。0 件なら飛ばす。

1. 対象を open issue 一覧（assignee または author が自分。`/github-issues` list で取る）とタイトル・内容で意味的に照合する
   - 一致する issue がある → タスク行に issue リンクを差し込む
   - 候補が複数ある・確信が持てない → `AskUserQuestion`（header: `issue紐付け`）で候補 issue（`#{number} {タイトル}`）を選択肢として提示して確定する。推測で紐付けを確定しない
2. 一致する issue がないタスクは、`AskUserQuestion`（header: `新規issue`、multiSelect: `true`）で「どのタスクを新規 issue として作成しますか?」と尋ねる。選択肢は該当タスク名（4 件超は複数回に分割）
3. 作成対象に選ばれた各タスクは `/github-issues` の create フローに従って issue を作成する。create フローの Step 1〜2 が「どのプロジェクト（repo）か」の確認を、Step 3〜4 が「詳細のヒアリングとドラフト擦り合わせ」を担うため、eod 側でこれらを簡略化・省略しない。作成後に返る issue URL をタスク行に差し込む
4. 作成しないと選ばれたタスクはリンクなしのタスク行のまま残す

- issue 紐付けありのタスク行: `- [ ] {タスク内容}（[{repo}#{number}]({issue の URL})）`。`{repo}` は org 修飾なしのリポジトリ名（org は Resily 固定）
  - 例: `- [ ] k 値の見直し（[{repo}#42](https://github.com/Resily/{repo}/issues/42)）`。`~/.config/dotfiles-local/eod.md`（git 管理外のローカル設定）があれば読み、そこにある実際の repo 名での例に従う。無ければこの書式だけで進める

#### `--sync` を付けたとき: dxp-sync と aitf-sync の画面

Step 4 の前に、2 つの skill（`$HOME/develop/obsidian/.claude/skills/{dxp-sync,aitf-sync}/SKILL.md`）を、`$HOME/develop/obsidian` を起点にそれぞれの手順どおりに実行する。

| 順 | skill | 実行のしかた |
|---|---|---|
| 1 | dxp-sync | `--apply` で同期し、優先ごとの全体像を出す |
| 2 | aitf-sync | 引数なしでプロジェクトの一覧を出す（GitHub への書き込みはしない） |

- 出た画面（表）は要約せず、そのまま会話に出す。完了報告より前に置く
- 同期でできた vault の変更は Step 4 の commit に入れる

### Step 4: Obsidian vault を commit & push

eod で生じた vault の全変更（日報・翌日デイリー等）を
git でコミットし、リモートへ push する。前のステップが一部失敗しても、
ここまでに生成・更新されたファイルは確実に保存する。

**前提:**
- vault: `$HOME/develop/obsidian`（git リポジトリ、upstream `origin/main`、
  リモートは private `cmb-sy/obsidian`）
- 全コマンドは `git -C $HOME/develop/obsidian ...` で実行し、`cd` しない

**処理:**
1. `git -C <vault> status --porcelain` で変更の有無を確認する。0件なら commit/push を
   スキップし、完了報告に「変更なし」と記録する
2. 変更がある場合:
   - `git -C <vault> add -A`
   - `git -C <vault> commit -m "eod: $(date +%F) 日次締め（日報・振り返り・翌日デイリー）"`
     - `eod:` 接頭辞で、Obsidian Git プラグインの定期 `vault backup:` コミットと区別する
     - フックをスキップしない（`--no-verify` 禁止）
   - `git -C <vault> push`
3. push が失敗した場合（non-fast-forward 等。別マシン / プラグインが先に push した可能性）:
   - **force push は禁止**。`git -C <vault> pull --rebase --autostash` を試み、競合がなければ再 push する
   - rebase が競合した場合はそこで停止し、エラー内容を完了報告に記録して手動解決を促す

**注意:**
- vault には作業メモや Slack 引用が含まれうるが、push 先は本人の **private** リポジトリで、
  Obsidian Git プラグインの定期バックアップと同一リモート。新たな公開は発生しない
- commit せず push だけ、のような中途状態を作らない。commit が成功した時のみ push する

### Step 5: 締めの skill

`~/.config/dotfiles-local/eod.md`（git 管理外のローカル設定）に「保存の後に実行する skill」の節があれば、そこにある skill を、今日を対象に順に実行する。節が無ければ何もしない。

- 先に下の「完了報告」の中身を出してから始める。質問や失敗で、日報の保存と報告を止めないため
- 外部への登録や投稿の承認は、呼んだ skill の決まりに従う。`/eod` の実行を、その承認とみなさない
- 今日が土日・祝日なら実行しない
- 途中で止まったら、理由と、続きから始めるコマンドを伝えて終える

---

## 完了報告

- 更新した日報ファイルパス（今日のデイリーを作成・復元したならその旨）
- 成果の材料: Slack・GitHub・セッションそれぞれの件数か取得失敗の理由、除外プロジェクト
- 更新したプロジェクト概要（ファイル・節・根拠。無ければ「変更なし」）
- 翌日デイリー（作成したパス or「既に存在のためスキップ」）と、引き継いだ件数
- `--issues` のとき: 紐付け n 件 / 新規作成 n 件 / リンクなし n 件
- Obsidian vault: commit ハッシュ（短縮）+ push 結果（変更なしならその旨 / push 失敗なら理由）
