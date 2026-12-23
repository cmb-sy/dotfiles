#!/usr/bin/env bats
# doc-check.sh: which docs a code change affects. Exit 0 none, 1 some, 2 error.

load "helpers/common"

setup() {
  make_tmpdir
  CMD="$REPO_DIR/claude/skills/doc-audit/scripts/doc-check.sh"
  cd "$TEST_TMPDIR"
  git init -q .
  git config user.email t@example.com
  git config user.name t
  mkdir src docs
  echo 1 > src/a.ts
  echo 1 > src/b.ts
  printf -- '---\ndepends-on:\n  - src/a.ts\n---\n# A\n' > docs/a.md
  git add . && git commit -qm one --no-verify
}

teardown() { cd "$REPO_DIR" && rm -rf "$TEST_TMPDIR"; }

@test "a change to a declared dependency reports the doc and exits 1" {
  echo 2 > src/a.ts
  run "$CMD"
  [ "$status" -eq 1 ]
  echo "$output" | grep -qF 'docs/a.md'
}

@test "an unrelated change exits 0" {
  echo 2 > src/b.ts
  run "$CMD"
  [ "$status" -eq 0 ]
}

@test "--range works, and a missing or unreadable range exits 2" {
  echo 2 > src/a.ts
  git commit -qam two --no-verify
  run "$CMD" --range HEAD~1..HEAD
  [ "$status" -eq 1 ]
  run "$CMD" --range
  [ "$status" -eq 2 ]
  run "$CMD" --range nosuch..HEAD
  [ "$status" -eq 2 ]
}
