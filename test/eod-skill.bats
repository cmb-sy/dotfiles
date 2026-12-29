#!/usr/bin/env bats
# test/eod-skill.bats — eod: anything that can ask or fail runs after the save.

load "helpers/common"

setup() { EOD="$REPO_DIR/claude/skills/eod/SKILL.md"; }

# line <fixed text>: number of the first line that has it.
line() { grep -nF -- "$1" "$EOD" | head -1 | cut -d: -f1; }

@test "締めの skill は、vault の保存を終えてから始める" {
  save="$(line '### Step 4: Obsidian vault')"
  after="$(line '### Step 5: 締めの skill')"
  [ -n "$save" ] || return 1
  [ "$save" -lt "$after" ]
}

@test "締めの skill は、後追いでは実行しない" {
  grep -qF '| Step 5 締めの skill | 実施しない |' "$EOD"
}

@test "/eod の実行を、外部への登録の承認とみなさない" {
  grep -qF '`/eod` の実行を、その承認とみなさない' "$EOD"
}
