#!/usr/bin/env bats
# debug-quick スキル（軽いバグ修正の経路）の仕様を文面で固定する。

load "helpers/common"

setup() {
  SK="$REPO_DIR/claude/skills/debug-quick/SKILL.md"
  CM="$REPO_DIR/claude/CLAUDE.md"
}

@test "frontmatter に name: debug-quick と description がある" {
  grep -qx 'name: debug-quick' "$SK"
  grep -q '^description:' "$SK"
}

@test "流れの要素がある" {
  for k in '再現テスト' '仮説' '最大 3 回' '対になる処理' '独立' '経路を問い直す'; do
    grep -qF "$k" "$SK"
  done
}

@test "止まる条件 3 つ" {
  grep -qF '3 ファイル以上' "$SK"
  grep -qF 'API・DB・インフラ・セキュリティ' "$SK"
  grep -qF '仮説が 3 回外れた' "$SK"
}

@test "判断の答えを規則として持つ" {
  grep -qF 'worktree は作らない' "$SK"
  grep -qF 'systematic-debugging は呼ばない' "$SK"
  grep -qF 'model は指定しない' "$SK"
  grep -qF '最大 2 回' "$SK"
  grep -qF 'RCA の md は作らない' "$SK"
}

@test "80 行以内" {
  [ "$(wc -l < "$SK")" -le 80 ]
}

@test "CLAUDE.md の経路の表に /debug-quick があり、大きなバグの行き先もある" {
  grep -q '^| `/debug-quick` |' "$CM"
  grep '^| superpowers 標準フロー |' "$CM" | grep -qF '大きなバグ'
}
