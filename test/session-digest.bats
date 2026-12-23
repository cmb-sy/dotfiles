#!/usr/bin/env bats
# herdr-issues --json の行を vault の md に書き出し、変わったときだけその 1 ファイルを commit して push する。偽の一覧と、手元の bare リポジトリで検査する。

load "helpers/common"
bats_require_minimum_version 1.5.0

# 2026-03-01 12:00:00 UTC.
NOW=1772366400

setup() {
  make_tmpdir
  export TZ=UTC
  git init -q --bare "$TEST_TMPDIR/remote.git"
  git clone -q "$TEST_TMPDIR/remote.git" "$TEST_TMPDIR/vault" 2>/dev/null
  git -C "$TEST_TMPDIR/vault" config user.email t@example.com
  git -C "$TEST_TMPDIR/vault" config user.name t
  git -C "$TEST_TMPDIR/vault" commit -q --allow-empty -m init
  git -C "$TEST_TMPDIR/vault" push -q origin HEAD 2>/dev/null
  cat > "$TEST_TMPDIR/issues" <<'EOF'
#!/bin/bash
[ "$1" = "--json" ] || exit 2
cat "$FAKE_JSON"
EOF
  chmod +x "$TEST_TMPDIR/issues"
  export FAKE_JSON="$TEST_TMPDIR/rows.json"
  export SESSION_DIGEST_ISSUES="$TEST_TMPDIR/issues"
  export SESSION_DIGEST_VAULT="$TEST_TMPDIR/vault"
  export SESSION_DIGEST_NOW="$NOW"
  export SESSION_DIGEST_ALLOWLIST="$TEST_TMPDIR/allowlist"
  printf '%s\n' '# comment' 'example-org/app' 'cmb-sy/dotfiles # mine' > "$SESSION_DIGEST_ALLOWLIST"
  OUT="$TEST_TMPDIR/vault/08_PJ/_セッション状況.md"
  CMD="$BATS_TEST_DIRNAME/../bin/session-digest"
}

teardown() { rm -rf "$TEST_TMPDIR"; }

rows() { printf '%s' "$1" > "$FAKE_JSON"; }

ONE='[{"repo":"example-org/app","repos":["example-org/app"],"number":2418,"tag":"相手待ち","summary":"レビューを依頼済み","age_seconds":3600},
 {"repo":"cmb-sy/dotfiles","repos":["cmb-sy/dotfiles"],"number":null,"tag":"作業中","summary":"a | b\nc","age_seconds":60},
 {"repo":null,"repos":[null],"number":7,"tag":"未着手","summary":"","age_seconds":null}]'

@test "rows become a table, working first, with issue links and absolute times" {
  rows "$ONE"
  run "$CMD"
  [ "$status" -eq 0 ]
  grep -q '^| 作業中 | cmb-sy/dotfiles | | a \\| b c | 03/01 11:59 |$' "$OUT"
  grep -q '^| 相手待ち | example-org/app | \[#2418\](https://github.com/example-org/app/issues/2418) | レビューを依頼済み | 03/01 11:00 |$' "$OUT"
  # 作業中 comes before 相手待ち.
  [ "$(grep -n '作業中 |' "$OUT" | cut -d: -f1)" -lt "$(grep -n '相手待ち |' "$OUT" | cut -d: -f1)" ]
  [ "$(git -C "$TEST_TMPDIR/remote.git" log --oneline | wc -l | tr -d ' ')" -eq 2 ]
}

@test "the same rows an hour later make no commit" {
  rows "$ONE"
  "$CMD"
  rows "$(printf '%s' "$ONE" | sed 's/"age_seconds":3600/"age_seconds":7200/; s/"age_seconds":60/"age_seconds":3660/')"
  SESSION_DIGEST_NOW=$((NOW + 3600)) run "$CMD"
  [ "$status" -eq 0 ]
  [[ "$output" == *"変化なし"* ]]
  [ "$(git -C "$TEST_TMPDIR/remote.git" log --oneline | wc -l | tr -d ' ')" -eq 2 ]
}

@test "other changes in the vault are not committed" {
  rows "$ONE"
  echo x > "$TEST_TMPDIR/vault/other.md"
  git -C "$TEST_TMPDIR/vault" add other.md
  "$CMD"
  [ -z "$(git -C "$TEST_TMPDIR/remote.git" show --name-only --format= HEAD | grep other.md)" ]
  git -C "$TEST_TMPDIR/vault" diff --cached --name-only | grep -q other.md
}

@test "a push rejected by a newer remote is retried after a rebase" {
  rows "$ONE"
  git clone -q "$TEST_TMPDIR/remote.git" "$TEST_TMPDIR/other" 2>/dev/null
  git -C "$TEST_TMPDIR/other" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m elsewhere
  git -C "$TEST_TMPDIR/other" push -q 2>/dev/null
  run "$CMD"
  [ "$status" -eq 0 ]
  [ "$(git -C "$TEST_TMPDIR/remote.git" log --oneline | wc -l | tr -d ' ')" -eq 3 ]
}

@test "a broken list writes nothing and fails" {
  printf 'not json' > "$FAKE_JSON"
  run "$CMD"
  [ "$status" -ne 0 ]
  [ ! -e "$OUT" ]
}

@test "rows outside the allowlist, look-alikes and rows with no repo are dropped" {
  rows '[{"repo":"cmb-sy/dotfiles","repos":["cmb-sy/dotfiles"],"tag":"作業中","summary":"KEEP","age_seconds":60},
   {"repo":"secret-org/app","repos":["secret-org/app"],"tag":"作業中","summary":"LEAK1","age_seconds":60},
   {"repo":"cmb-sy/dotfiles-work","repos":["cmb-sy/dotfiles-work"],"tag":"作業中","summary":"LEAK2","age_seconds":60},
   {"repo":null,"repos":[null],"number":7,"tag":"未着手","summary":"LEAK3","age_seconds":null}]'
  run "$CMD"
  [ "$status" -eq 0 ]
  grep -qF KEEP "$OUT"
  [ "$(grep -cE 'LEAK|secret-org' "$OUT")" -eq 0 ]
}

@test "without an allowlist nothing is written, and an empty one lets no row out" {
  rows "$ONE"
  : > "$SESSION_DIGEST_ALLOWLIST"
  run "$CMD"
  [ "$status" -eq 0 ]
  [ "$(grep -cE 'example-org|dotfiles' "$OUT")" -eq 0 ]
  rm "$SESSION_DIGEST_ALLOWLIST" "$OUT"
  run "$CMD"
  [ "$status" -ne 0 ]
  [ ! -e "$OUT" ]
}

@test "a row is dropped when any session in it is elsewhere, unknown or unstated" {
  rows '[{"repo":"cmb-sy/dotfiles","repos":["cmb-sy/dotfiles","example-org/app"],"tag":"作業中","summary":"KEEP","age_seconds":60},
   {"repo":"cmb-sy/dotfiles","repos":["cmb-sy/dotfiles","secret-org/app"],"tag":"作業中","summary":"LEAK1","age_seconds":60},
   {"repo":"cmb-sy/dotfiles","repos":["cmb-sy/dotfiles",null],"tag":"作業中","summary":"LEAK2","age_seconds":60},
   {"repo":"cmb-sy/dotfiles","tag":"作業中","summary":"LEAK3","age_seconds":60}]'
  run "$CMD"
  [ "$status" -eq 0 ]
  grep -qF KEEP "$OUT"
  [ "$(grep -c LEAK "$OUT")" -eq 0 ]
}
