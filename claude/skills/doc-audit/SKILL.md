---
name: doc-audit
description: >-
  プロジェクト全体または特定コミット範囲のドキュメントを棚卸ししたいときに使う監査スキル。
  4 Layer 構造で md の陳腐化・欠落・矛盾・depends-on 不整合・未文書化知識を検出し、ユーザー承認後に修正する。
  コードの変更に影響を受ける md だけを見つけて直すときは --affected を付ける。フラグ（--affected / --deps / --hygiene / --coverage / --knowledge / --meta / --range / --full / --swarm）の詳細は本文のインターフェースを参照。
user-invocable: true
---

ドキュメント監査スキル。4 Layer 構造でドキュメントの陳腐化・欠落・矛盾を検出し、ユーザー承認後に修正する。

## インターフェース

`/doc-audit` の引数で実行モードを指定する。

| 引数 | 動作 |
|------|------|
| (なし) | Scope B（全体棚卸し）で全 Layer 実行 |
| `--affected [<commit>..<commit>]` | コードの変更に影響を受ける md だけを検出して直す（下の「変更の影響だけを直す」）。範囲を省くと未 commit の変更が対象 |
| `--deps` | depends-on 検証のみ（Layer 1 + deps-analyzer） |
| `--hygiene` | 衛生チェックのみ（Layer 1 + coherence-analyzer） |
| `--coverage` | ドキュメント欠落検出のみ（Layer 0 + Layer 1 + coverage-analyzer） |
| `--knowledge` | 未文書化知識検出のみ（Layer 0 + business-rule + architecture） |
| `--meta` | メタドキュメント検査のみ（readme-analyzer + claude-md-analyzer） |
| `--range <commit>..<commit>` | commit 範囲に限定（Scope A 相当） |
| `--full` | 全 md 対象（デフォルト） |
| `--swarm` | エージェントチーム構成で実行 |

## 実行フロー

### Layer 0: Exploration

既存の並列探索エージェントをドキュメント観点の入力スコープで起動する:

```
code-explorer:    git diff 変更ファイル起点のコードフロー → 公開インターフェース特定
code-architect:   プロジェクト構造 + CLAUDE.md → アーキテクチャパターン全体像
impact-analyzer:  git diff 逆依存 → depends-on 未宣言のドキュメント候補
```

`--swarm` 有効時は Exploration Team（TeamCreate）で実行。`--deps`/`--hygiene` モードではスキップ。

### Layer 1: Script

スキルディレクトリからの相対パスで実行:

スクリプトは JSON を標準出力に書くだけなので、**必ず成果物としてリダイレクトする**。
`done-criteria/phase-6-doc-audit.md` がこのファイルを読んで監査するため、残さないと証跡を辿れない。

````bash
mkdir -p artifacts/doc-audit
OUT=artifacts/doc-audit/phase-6-script-output.json

# 全 md 対象
bash "$(dirname "$SKILL_PATH")/scripts/doc-audit.sh" --full --json | tee "$OUT"

# commit 範囲指定
bash "$(dirname "$SKILL_PATH")/scripts/doc-audit.sh" --range HEAD~5..HEAD --json | tee "$OUT"

# undeclared チェックのみ（Audit Gate 再検証用）
bash "$(dirname "$SKILL_PATH")/scripts/doc-audit.sh" --check-undeclared --json | tee "$OUT"
````

### Layer 2: Analysis

Layer 1 の JSON 結果 + Layer 0 の探索結果をエージェントにフィードする。

**構造系:**
- deps-analyzer（Layer 1 の broken_deps/undeclared_deps が 0 件ならスキップ）
- coverage-analyzer（常時起動）
- coherence-analyzer（Layer 1 の stale_signals/orphaned_docs が 0 件ならスキップ）

**知識系:**
- business-rule-analyzer（常時起動、Scope B のみ）
- architecture-analyzer（常時起動、Scope B のみ）
- readme-analyzer（常時起動）
- claude-md-analyzer（常時起動）

`--swarm` 有効時は7エージェントを Audit Team（TeamCreate）で実行し、メンバー間相互検証を行う。

非 swarm 時は並列 Agent 呼び出し。

### Layer 3: Fix

統合レポートは提示するだけでなく `artifacts/doc-audit/phase-6-report.json` に書き出す。
`done-criteria/phase-6-doc-audit.md` がこのファイルを読んで監査するので、**キー名は監査側に合わせる**:

```json
{
  "orphaned_docs": [
    { "path": "docs/x.md", "status": "deleted", "user_decision": "..." }
  ],
  "stale_signals": [], "coherence": [], "missing_documentation": [],
  "undocumented_business_rule": [], "undocumented_design_decision": [],
  "readme_consistency": [], "claude_md_consistency": []
}
```

`status` は処理の結果を表す。カテゴリごとに取り得る値が違う（孤立は
`deleted`/`linked`/`skipped`、陳腐化と内容更新は `updated`/`fixed`/`skipped`）。
`skipped` の場合は `user_decision` にユーザーの判断理由を入れる — 監査側が
「明示的にスキップした」ことを「未処理」と区別できない。

統合レポートをユーザーに提示し、各 finding について:

- **修正する** → fix_type に応じた修正を実行:
  - `deps_fix`: depends-on を Edit で修正
  - `content_update`: 「変更の影響だけを直す」の手順で更新
  - `new_doc`: feature-implementer エージェントでドキュメント新規作成
  - `delete`: ユーザー確認後にファイル削除
  - `merge`: ユーザー確認後にドキュメント統合
- **スキップ** → この finding は対応不要
- **後で対応** → 記録だけ残す

### 監査

修正を終えたら、phase-auditor エージェントに `done-criteria/phase-6-doc-audit.md` で判定させる。blocker が残れば直して、最大 2 回やり直す。`--affected` と、1 種類だけ調べるモードでは行わない。

### 変更の影響だけを直す

`scripts/doc-check.sh` が、depends-on と Markdown リンクから、変更に影響を受ける md を出す。独自にファイル走査しない。

````bash
# 未 commit の変更
bash "$(dirname "$SKILL_PATH")/scripts/doc-check.sh"
# commit 範囲
bash "$(dirname "$SKILL_PATH")/scripts/doc-check.sh" --range HEAD~3..HEAD
# ファイルを直接指定
bash "$(dirname "$SKILL_PATH")/scripts/doc-check.sh" --files src/api.ts src/handler.ts
````

終了コードは 0 が影響なし、1 が影響あり、2 がエラー。影響ありの md ごとに「更新する / スキップ / 後で対応」を AskUserQuestion で聞き、更新するものは md と変更コードを読んで差分を見せ、承認後に書く。

`--affected` ではこの節だけを行う。監査では depends-on の修正後に行い、出力を
`artifacts/doc-audit/phase-6-doc-check.log` に残す（D6-05 がこのログを読む）:

```
depends-on 修正完了
    ↓
doc-check.sh 実行（修正済み depends-on で影響検出）
    ↓
影響ドキュメントの内容更新
    ↓
新規ドキュメント作成（fix_type=new_doc の findings）
    ↓
doc-audit.sh --check-undeclared（新規ドキュメントの整合性確認）
```

## 制約

- ドキュメント更新前に必ずユーザー承認を得る。自動更新は禁止
- スクリプト（Layer 1）の出力をそのまま解釈する。独自にファイル走査しない
- エージェントの findings は confidence 0.80 未満を除外
- 設定されている言語で出力する
