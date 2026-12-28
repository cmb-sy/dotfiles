#!/usr/bin/env bats
# test/skill-hygiene.bats — a skill md is an instruction sheet, not a changelog.

load "helpers/common"

# claude/skills is live (hot-reloaded as ~/.claude/skills), so probe skills a
# test writes there must go even when the test fails midway.
teardown() {
  if [ "${#PROBE_DIRS[@]}" -gt 0 ]; then
    rm -rf "${PROBE_DIRS[@]}"
  fi
  return 0
}

# Prints one finding per line as "<kind> <file>:<line>: <match>".
#
# What stays allowed is the wording that an instruction needs:
#   - a date inside a `code span` or a path (`docs/plans/2026-03-06-x.md`) is a
#     format example, not a record of change
#   - a live compat rule says what to do (「2026-07-10 以前の旧リンクも同一視
#     する」), so a nearby 以前 / 場合 / 同一視 marks a condition, not history
skill_history_findings() {
  python3 - "$REPO_DIR/claude/skills" <<'PY'
import pathlib, re, sys

DATE = re.compile(r'20\d\d-\d\d(?:-\d\d)?|\d{1,2}月\d{1,2}日')
LINEAGE = re.compile(r'旧 [A-Za-z][A-Za-z0-9_-]*')
REMOVAL = re.compile(r'[はをも]廃止')
LIVE = re.compile(r'以前|以降|時点|なら|場合|とき|使わない|同一視|受け付け')

# Every md a skill loads, not only SKILL.md: shared specs, references and
# done-criteria are read at run time too, so the rule applies there as well.
#
# synced/ and .trash/ are the exception: those skills come down from claude.ai, are
# overwritten by the next sync, and are not authored here. Holding them to a
# rule about how this repo writes skills fails a check nobody can fix.
for path in sorted(pathlib.Path(sys.argv[1]).rglob('*.md')):
    if {'synced', '.trash'} & set(path.parts):
        continue
    for num, line in enumerate(path.read_text().splitlines(), 1):
        bare = re.sub(r'`[^`]*`', '', line)
        for kind, pattern in (('dated', DATE), ('lineage', LINEAGE), ('removal', REMOVAL)):
            for hit in pattern.finditer(bare):
                head, tail = bare[:hit.start()], bare[hit.end():hit.end() + 12]
                if kind == 'dated' and (tail[:1] in '-.' or head[-1:] == '/'):
                    continue
                if LIVE.search(tail) or LIVE.search(head[-12:]):
                    continue
                print(f'{kind} {path}:{num}: {hit.group(0)}')
PY
}

skill_findings_of_kind() {
  skill_history_findings | grep "^$1 " || true
}

@test "no skill md carries a dated change note" {
  found="$(skill_findings_of_kind dated)"
  echo "$found"
  hits=$(echo "$found" | grep -c . ) || hits=0
  [ "$hits" -eq 0 ]
}

@test "no skill md describes what it absorbed or replaced" {
  found="$(skill_findings_of_kind lineage)"
  echo "$found"
  hits=$(echo "$found" | grep -c . ) || hits=0
  [ "$hits" -eq 0 ]
}

@test "no skill md records that something was removed" {
  found="$(skill_findings_of_kind removal)"
  echo "$found"
  hits=$(echo "$found" | grep -c . ) || hits=0
  [ "$hits" -eq 0 ]
}

# --- 外向き操作の承認ゲート ---
#
# 手順書に「起票する」「投稿する」と書くと、それが実行の許可として読まれる。
# issue は他メンバーへ通知が飛び、削除しても既読の痕跡は消えない。書いてよいのは
# 内容の指針までで、実行のタイミングは毎回ユーザーが決める。
#
# 検査は「承認」という語の件数ではなく、打ち消しの宣言そのものに当てる。語を
# 数えるだけだと、無関係な文脈の「承認」に当たって空振りする。
# 拾うのは命令形だけ。語だけで探すと、業務語彙の言い換え表に載っている
# 「`gh issue create` で起票」のような用例に当たって空振りする。
outward_skills() {  # 外向き操作を指示している SKILL.md を列挙
  grep -rl '起票する\|Slack へ投稿する\|外部サービスへ共有する' \
    "$REPO_DIR"/claude/skills/*/SKILL.md
}

# 2 つを別々に求める。片方だけだと、もう片方を消しても検査が通ってしまう。
#   打ち消し = この記述は実行の許可ではない、という明示
#   待ち     = 承認が来るまで投稿しない、という手順
@test "起票を指示するスキルは、それが許可でないことを明示している" {
  missing=""
  for f in $(outward_skills); do
    n=$(grep -c '許可ではない' "$f") || n=0
    [ "$n" -gt 0 ] || missing="$missing ${f#"$REPO_DIR"/claude/skills/}"
  done
  [ -z "$missing" ] || { echo "「許可ではない」の明示が無い:$missing"; return 1; }
}

@test "起票を指示するスキルは、承認を待つ手順を持っている" {
  missing=""
  for f in $(outward_skills); do
    n=$(grep -c '承認を得てから\|承認を待つ\|草案を提示して止まる\|草案だけを見せる' "$f") || n=0
    [ "$n" -gt 0 ] || missing="$missing ${f#"$REPO_DIR"/claude/skills/}"
  done
  [ -z "$missing" ] || { echo "承認を待つ手順が無い:$missing"; return 1; }
}

# 打ち消しは「起票する」と同じ節に無いと届かない。ファイルのどこかにあれば
# よいことにすると、別の節（Phase 6 の「承認つき適用」等）に当たって空振りする。
@test "起票を指示する節に、打ち消しの宣言が同じ節内にある" {
  run python3 -c "
import glob, re, sys
NG = []
for path in sorted(glob.glob('$REPO_DIR/claude/skills/*/SKILL.md')):
    text = open(path, encoding='utf-8').read()
    # '## ' 見出しで節に割る
    parts = re.split(r'^(## .*)\$', text, flags=re.M)
    secs = list(zip(parts[1::2], parts[2::2]))
    for head, body in secs:
        # 起票のやり方を書いている節だけを見る。禁止事項の一覧（Red Flags）にも
        # 「起票する」は現れるが、そこは打ち消しの置き場ではない。手順の節は
        # 必ず起票の入口（/github-issues）を名指しするので、それで見分ける。
        if '起票する' not in body or '/github-issues' not in body:
            continue
        whole = head + body
        if '許可ではない' not in whole:
            NG.append(path.split('/skills/')[1] + ' / ' + head.strip())
print(','.join(NG) if NG else 'OK')
"
  [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -qF "OK"
}

@test "同期されたスキルは検査対象から外れている" {
  # 外し方が緩すぎると自作スキルまで検査されなくなるので、両方を確かめる。
  synced="$REPO_DIR/claude/skills/synced/probe-check/SKILL.md"
  own="$REPO_DIR/claude/skills/probe-check-own/SKILL.md"
  PROBE_DIRS=("${synced%/*}" "${own%/*}")
  mkdir -p "${PROBE_DIRS[@]}"
  printf -- '- 2026-07-10 に計測した。\n' > "$synced"
  printf -- '- 2026-07-10 に計測した。\n' > "$own"
  found="$(skill_findings_of_kind dated)"
  printf '%s' "$found" | grep -qF 'probe-check-own'
  n=$(printf '%s' "$found" | grep -c 'synced/probe-check/') || n=0
  [ "$n" -eq 0 ]
}

# --- 勤務先固有の一覧は公開 repo に置かない ---
#
# repo 名の一覧や業務内容は ~/.config/dotfiles-local/<skill>.md（git 管理外）に
# 置き、スキルはそれがあれば読む。組織名だけ（`Resily` 単体や `Resily/{repo}` の
# 書式）は対象外で、名指しされた repo（`Resily/<名前>`）だけを数える。
# テストは組織名で拒否を確かめるので、架空の repo 名（probe-repo）だけを許す。
# 大文字小文字は clone の仕方で揺れるので区別しない。
EMPLOYER_REPO_RE='Resily/[A-Za-z0-9]'
FAKE_REPO_RE='Resily/probe-repo(\.git)?([^A-Za-z0-9_.-]|$)'

employer_repo_findings() {
  git -C "$REPO_DIR" grep -n -i -E "$EMPLOYER_REPO_RE" -- claude test bin \
    | grep -v -i -E "$FAKE_REPO_RE" || true
}

@test "claude/ test/ bin/ に勤務先の repo 名（org/名前）が出ない" {
  found="$(employer_repo_findings)"
  echo "$found"
  hits=$(printf '%s' "$found" | grep -c .) || hits=0
  [ "$hits" -eq 0 ]
}

@test "勤務先の repo 名の検査は、名指しを拾い架空の名前だけを通す" {
  # The samples are built by concatenation so this file never matches itself.
  org="Resi""ly"
  hits=$(printf '%s\n' "$org/some-app" "${org}/Other" | grep -c -i -E "$EMPLOYER_REPO_RE") || hits=0
  [ "$hits" -eq 2 ]
  lower=$(printf '%s\n' "resi""ly/some-app" | grep -c -i -E "$EMPLOYER_REPO_RE") || lower=0
  [ "$lower" -eq 1 ]
  kept=$(printf '%s\n' "$org/probe-repo.git" "$org/probe-repo" "$org/probe-repository" \
    | grep -v -i -E "$FAKE_REPO_RE" | grep -c .) || kept=0
  [ "$kept" -eq 1 ]
}

@test "勤務先固有の一覧を外したスキルは、ローカル設定を読む宣言を持つ" {
  missing=""
  for f in "$REPO_DIR/claude/skills/github-issues/SKILL.md" "$REPO_DIR/claude/skills/eod/SKILL.md" "$REPO_DIR/claude/skills/meeting-issues/SKILL.md"; do
    skill=$(basename "$(dirname "$f")")
    n=$(grep -cF "~/.config/dotfiles-local/$skill.md" "$f") || n=0
    [ "$n" -gt 0 ] || missing="$missing $skill"
  done
  [ -z "$missing" ] || { echo "ローカル設定を読む宣言が無い:$missing"; return 1; }
}
