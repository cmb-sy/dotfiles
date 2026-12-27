#!/usr/bin/env bats
# autopilot スキル（承認 1 回で最後まで進める経路）の仕様を文面で固定する。

load "helpers/common"

setup() {
  SK="$REPO_DIR/claude/skills/autopilot/SKILL.md"
  CM="$REPO_DIR/claude/CLAUDE.md"
}

@test "frontmatter に name: autopilot と description がある" {
  grep -qx 'name: autopilot' "$SK"
  grep -q '^description:' "$SK"
}

@test "superpowers の 3 skill を呼ぶ" {
  grep -qF 'superpowers:brainstorming' "$SK"
  grep -qF 'superpowers:writing-plans' "$SK"
  grep -qF 'superpowers:subagent-driven-development' "$SK"
}

@test "計画に判断の表の見出し行がある" {
  grep -qxF '| 確認してほしい | 途中で出そうな判断 | 答え | 理由 |' "$SK"
}

@test "判断の表は確認してほしい行に印を付け、セルを 1 文に絞る" {
  grep -qF '`確認してほしい` に `◻️` を付け、表の上に並べる' "$SK"
  grep -qF 'セルは 1 文までにする' "$SK"
}

@test "止まってよいのは 3 つ" {
  grep -qF '外向き操作' "$SK"
  grep -qF '戻せない操作' "$SK"
  grep -qF '計画の前提が崩れた' "$SK"
}

@test "報告の 4 節" {
  for h in '## やったこと' '## 確かめた証拠' '## 推奨で決めた判断' '## 研鑽'; do
    grep -qxF "$h" "$SK"
  done
}

@test "研鑽は 6 軸から 1〜2 個と問い 1 つ" {
  for k in '問題の定義' '設計の天秤' 'AI の出力の検証' '壊れ方と観測' 'データの意味' '安全と統制' '自分で確かめる問い'; do
    grep -qF "$k" "$SK"
  done
}

@test "承認は設計の 1 回" {
  grep -qF '承認は設計の 1 回' "$SK"
  grep -qF 'writing-plans の承認は取らない' "$SK"
}

@test "link は md-view で出す" {
  grep -qF '"$HOME/dotfiles/bin/md-view"' "$SK"
}

@test "md-view の出す URL は種類を決めつけずにそのまま貼る" {
  grep -qF '出力された URL をそのままチャットに貼る' "$SK"
  [ "$(grep -c 'file://' "$SK")" -eq 0 ]
}

@test "git 管理外は info/exclude" {
  grep -qF '.git/info/exclude' "$SK"
  grep -qF 'git check-ignore' "$SK"
}

@test "CLAUDE.md の経路表に任せきりがある" {
  grep -q '^| 任せきり' "$CM"
}

@test "CLAUDE.md の例外 2 つ" {
  grep -qF '報告 md の研鑽' "$CM"
  grep -qF '全文は link' "$CM"
}

@test "生成した html も git 管理外にする" {
  grep -qF 'docs/superpowers/**/*.html' "$SK"
}

@test "CLAUDE.md の Git Workflow に任せきり中の commit がある" {
  grep -qF '3 択なし' "$CM"
}

@test "任せきりの行はいきなり実装の行より前" {
  a=$(grep -n '^| 任せきり' "$CM" | cut -d: -f1)
  b=$(grep -n '^| \*\*いきなり実装' "$CM" | cut -d: -f1)
  [ -n "$a" ]
  [ "$a" -lt "$b" ]
}

@test "任せきりの行は設計の承認で始まる" {
  grep '^| 任せきり' "$CM" | grep -qF '設計を 1 回承認'
}

# --- 承認を最初にまとめる ---

gate() { sed -n '/^# 外向き操作の承認ゲート/,/^# マルチエージェント/p' "$CM"; }
upfront() { sed -n '/^## 始める前に出す一覧/,/^## 実行中は止まらない/p' "$SK"; }
running() { sed -n '/^## 実行中は止まらない/,/^## 置き場所/p' "$SK"; }

@test "始める前の一覧に、外向き操作の草案・上書きと削除・権限がある" {
  upfront | grep '^- \*\*外向き操作\*\*' | grep -qF '草案の全文'
  upfront | grep -q '^- \*\*上書き・削除\*\*'
  upfront | grep -q '^- \*\*権限\*\*'
}

@test "止まっても残りを終えてから、最後に 1 回だけ聞く" {
  running | grep -qF '残りを全部終えてから、最後に 1 回だけまとめて聞く'
}

@test "承認ゲートと autopilot は、一覧で承認済みの操作を聞き直さない" {
  gate | grep -qF '途中で聞き直さない'
  running | grep -qF '一覧で承認された操作は聞き直さずに実行する'
}

@test "一覧に無い外向き操作と戻せない操作は、両方の文書で聞く" {
  gate | grep -q '^- 一覧に無い外向き操作'
  gate | grep '^- 戻せない操作' | grep -qF '最初の一覧に載っていても'
  running | grep -q '^1\. 一覧で承認されていない外向き操作'
  running | grep '^2\. 戻せない操作' | grep -qF '一覧に載せて承認されていても'
}

@test "承認ゲートに、例外と食い違う「例外なく」が残っていない" {
  [ "$(gate | grep -cF '例外なく')" -eq 0 ]
}
