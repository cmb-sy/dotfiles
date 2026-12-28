#!/usr/bin/env bats
# test/repo-study.bats — repo_study.py: the inventory of a repository, and the
# check of the page that explains it.

load "helpers/common"

setup() {
  make_tmpdir
  # The user's own git settings rewrite remote URLs and install hooks.
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  CMD="$REPO_DIR/claude/skills/repo-study/scripts/repo_study.py"
  R="$(make_tmp_git_repo)"
}

teardown() { cd "$REPO_DIR" && rm -rf "$TEST_TMPDIR" "$R"; }

# lines <path> <n>: a file in the repository whose n lines read 1, 2, 3...
lines() {
  mkdir -p "$(dirname "$R/$1")"
  awk -v n="$2" 'BEGIN { for (i = 1; i <= n; i++) print i }' > "$R/$1"
}

# bytes <path> <n>: a text file of exactly n bytes.
bytes() {
  mkdir -p "$(dirname "$R/$1")"
  head -c "$2" /dev/zero | tr '\0' 'a' > "$R/$1"
}

commit() {
  git -C "$R" add -A
  git -C "$R" -c user.email="test@example.com" -c user.name="test" commit -q -m "test"
  SHA="$(git -C "$R" rev-parse HEAD)"
}

# rows [option...]: class, path and reason of every file, without the header.
rows() { "$CMD" inventory "$R" "$@" | grep -v '^#' | cut -f1,3,4; }

# same <expected>: the piped text must equal it.
same() { diff <(printf '%s\n' "$1") -; }

# refuses <message> <argument...>: stops with 2 and says why.
refuses() {
  local why="$1"
  shift
  run "$CMD" "$@"
  echo "$output"
  [ "$status" -eq 2 ] || return 1
  printf '%s\n' "$output" | grep -qF -- "$why"
}

# --- inventory ---

@test "棚卸しは commit・URL・件数に続けて、全ファイルを 4 列でパス順に出す" {
  git -C "$R" remote add origin https://github.com/owner/repo.git
  lines README.md 2
  bytes a.csv 20481
  lines b.lock 1
  lines c/run 3
  commit
  run "$CMD" inventory "$R"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | same "$(printf '# commit %s
# url https://github.com/owner/repo
# read 2 skim 1 skip 1
read\t4\tREADME.md\t
skim\t20481\ta.csv\t20 KB を超えるデータ
skip\t2\tb.lock\tロックファイル
read\t6\tc/run\t' "$SHA")"
}

@test "読まなくてよいファイルは、理由つきで skip になる" {
  for f in .terraform.lock.hcl .venv/lib/a.py go.sum lib/third_party/b.c node_modules/c/index.js \
    s/d.js.map s/e.min.css s/f.min.js vendor/g.go web/package-lock.json web/yarn.lock; do
    lines "$f" 1
  done
  printf 'a\0b\n' > "$R/logo.png"
  ln -s "$TEST_TMPDIR" "$R/link"
  mkdir "$R/sub"
  git -C "$R" update-index --add --cacheinfo "160000,$(git -C "$R" rev-parse HEAD),sub"
  commit
  rows | same "$(printf 'skip\t%s\t%s\n' \
    .terraform.lock.hcl ロックファイル \
    .venv/lib/a.py 外部のコード \
    go.sum ロックファイル \
    lib/third_party/b.c 外部のコード \
    link シンボリックリンク \
    logo.png バイナリ \
    node_modules/c/index.js 外部のコード \
    s/d.js.map ソースマップ \
    s/e.min.css 圧縮済みのコード \
    s/f.min.js 圧縮済みのコード \
    sub サブモジュール \
    vendor/g.go 外部のコード \
    web/package-lock.json ロックファイル \
    web/yarn.lock ロックファイル)"
}

@test "バイナリかどうかは、先頭 8000 バイトに NUL があるかで決める" {
  { head -c 7999 /dev/zero | tr '\0' 'a'; printf '\0'; } > "$R/inside"
  { head -c 8000 /dev/zero | tr '\0' 'a'; printf '\0'; } > "$R/outside"
  commit
  rows | cut -f1,2 | same "$(printf 'skip\tinside\nread\toutside')"
}

@test "大きいデータと大きいテキストは skim、境目ちょうどは read になる" {
  for ext in csv ipynb json jsonl sql svg tsv xml; do bytes "over.$ext" 20481; done
  bytes UPPER.CSV 20481
  bytes at.json 20480
  bytes code.py 204800
  bytes long.py 204801
  commit
  rows | same "$(printf '%s\t%s\t%s\n' \
    skim UPPER.CSV '20 KB を超えるデータ' \
    read at.json '' \
    read code.py '' \
    skim long.py '200 KB を超えるテキスト' \
    skim over.csv '20 KB を超えるデータ' \
    skim over.ipynb '20 KB を超えるデータ' \
    skim over.json '20 KB を超えるデータ' \
    skim over.jsonl '20 KB を超えるデータ' \
    skim over.sql '20 KB を超えるデータ' \
    skim over.svg '20 KB を超えるデータ' \
    skim over.tsv '20 KB を超えるデータ' \
    skim over.xml '20 KB を超えるデータ')"
}

@test "拡張子の無いファイル・隠しファイル・空のファイルと、名前が紛らわしいファイルは read になる" {
  for f in .env.sample bin/tool build/a.js dist/b.js lock.py sourcemap.py tools/vendor; do lines "$f" 1; done
  lines empty 0
  commit
  rows | same "$(printf 'read\t%s\t\n' .env.sample bin/tool build/a.js dist/b.js empty lock.py sourcemap.py tools/vendor)"
}

@test "空白・#・日本語・: を含むパスを、そのまま 1 行に出す" {
  for f in 'a b.txt' 'c#d.txt' 'e:12' '"q".txt' '設計/図　1.md'; do lines "$f" 1; done
  commit
  rows | same "$(printf 'read\t%s\t\n' '"q".txt' 'a b.txt' 'c#d.txt' 'e:12' '設計/図　1.md')"
}

@test "改行などの制御文字と UTF-8 でないバイトは、パスの中で \\x の形になる" {
  lines "$(printf 'Icon\r')" 1
  lines "$(printf 'a\tb\nc')" 1
  git -C "$R" add -A
  oid="$(git -C "$R" hash-object -w "$R/$(printf 'Icon\r')")"
  git -C "$R" update-index --add --cacheinfo "100644,$oid,$(printf 'z\377')"
  git -C "$R" -c user.email="test@example.com" -c user.name="test" commit -q -m "test"
  rows | same "$(printf 'read\t%s\t\n' 'Icon\x0d' 'a\x09b\x0ac' 'z\xff')"
}

@test "作業フォルダの変更・削除・未追跡は入らず、commit の中身だけを見る" {
  lines a.py 3
  lines gone.py 1
  commit
  lines a.py 90
  rm "$R/gone.py"
  lines new.py 1
  run "$CMD" inventory "$R"
  printf '%s\n' "$output" | grep -v '^#' | same "$(printf 'read\t6\ta.py\t\nread\t2\tgone.py\t')"
}

@test "--commit で前の commit を読み、無い commit は 2 で終わる" {
  lines old.py 1
  commit
  first="$SHA"
  lines new.py 1
  commit
  run "$CMD" inventory "$R" --commit HEAD~1
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qxF "# commit $first"
  printf '%s\n' "$output" | grep -v '^#' | cut -f3 | same old.py
  refuses 'commit が無い' inventory "$R" --commit nope
  refuses 'commit が無い' inventory "$R" --commit ''
  refuses 'commit が無い' inventory "$R" --commit=--since=yesterday
}

@test "--scope はその下だけを出し、名前の似た隣は出さない" {
  for f in src/a.py src/in/b.py src-old/c.py src.py; do lines "$f" 1; done
  commit
  for scope in src src/ ./src; do
    run "$CMD" inventory "$R" --scope "$scope"
    printf '%s\n' "$output" | grep -qxF '# read 2 skim 0 skip 0'
    printf '%s\n' "$output" | grep -v '^#' | cut -f3 | same "$(printf 'src/a.py\nsrc/in/b.py')"
  done
  rows --scope src/a.py | cut -f2 | same src/a.py
  [ "$(rows --scope . | grep -c .)" -eq 4 ]
}

@test "読むものが無いときは、理由を出して 2 で終わる" {
  refuses 'ファイルが 1 つも無い' inventory "$R"
  lines src/a.py 1
  commit
  refuses 'ファイルが 1 つも無い' inventory "$R" --scope nope
  refuses 'ファイルが 1 つも無い' inventory "$R" --scope ..
  git init -q "$TEST_TMPDIR/no-commit"
  refuses 'commit が無い' inventory "$TEST_TMPDIR/no-commit"
}

@test "リポジトリの一番上でない所は、理由を出して 2 で終わる" {
  lines src/a.py 1
  commit
  mkdir "$TEST_TMPDIR/plain"
  refuses 'git リポジトリとして開けない' inventory "$TEST_TMPDIR/plain"
  refuses 'フォルダが無い' inventory "$TEST_TMPDIR/none"
  # An unset variable must not fall back to the current folder.
  cd "$R"
  refuses 'フォルダが無い' inventory ''
  refuses '--scope src' inventory "$R/src"
}

@test "GitHub の remote はどの書き方でも同じ https の URL になり、書かれた鍵は出ない" {
  lines a.py 1
  commit
  git -C "$R" config url.https://github.com/.insteadOf short:
  git -C "$R" remote add origin none
  user="git@"
  key="me:pw@"
  for remote in https://github.com/owner/repo https://github.com/owner/repo.git \
    https://github.com/owner/repo/ https://GitHub.com/owner/repo "https://${key}github.com/owner/repo.git" \
    "${user}github.com:owner/repo.git" "ssh://${user}github.com/owner/repo.git" \
    "ssh://${user}ssh.github.com:443/owner/repo.git" git://github.com/owner/repo.git short:owner/repo; do
    git -C "$R" remote set-url origin "$remote"
    run "$CMD" inventory "$R"
    echo "$remote: $output"
    printf '%s\n' "$output" | grep -qxF '# url https://github.com/owner/repo'
    [ "$(printf '%s\n' "$output" | grep -cF "$key")" -eq 0 ]
  done
}

@test "GitHub でない remote と、remote の無いリポジトリでは URL が空になる" {
  lines a.py 1
  commit
  run "$CMD" inventory "$R"
  printf '%s\n' "$output" | grep -qxF '# url '
  git -C "$R" remote add origin none
  for remote in https://gitlab.com/owner/repo https://github.com.example.com/owner/repo \
    https://notgithub.com/owner/repo https://example.com/github.com/owner/repo \
    /srv/github.com/owner/repo https://github.com/owner; do
    git -C "$R" remote set-url origin "$remote"
    run "$CMD" inventory "$R"
    echo "$remote: $output"
    printf '%s\n' "$output" | grep -qxF '# url '
  done
}

@test "origin が GitHub でなければほかの remote を使い、origin があれば origin を使う" {
  lines a.py 1
  commit
  git -C "$R" remote add origin https://gitlab.com/owner/repo
  git -C "$R" remote add github https://github.com/owner/mirror
  "$CMD" inventory "$R" | grep -qxF '# url https://github.com/owner/mirror'
  git -C "$R" remote set-url origin https://github.com/owner/repo
  "$CMD" inventory "$R" | grep -qxF '# url https://github.com/owner/repo'
}

@test "中身が欠けたリポジトリは、読めないファイルを示して 2 で終わる" {
  lines a.py 1
  commit
  oid="$(git -C "$R" rev-parse HEAD:a.py)"
  mv "$R/.git/objects/${oid:0:2}/${oid:2}" "$TEST_TMPDIR/gone"
  refuses '中身を読めない: a.py' inventory "$R"
}

@test "途中で壊れたファイルは、短いまま読まずに 2 で終わる" {
  lines a.py 20000
  lines b.py 1
  commit
  oid="$(git -C "$R" rev-parse HEAD:a.py)"
  object="$R/.git/objects/${oid:0:2}/${oid:2}"
  head -c 9000 "$object" > "$TEST_TMPDIR/half"
  mv -f "$TEST_TMPDIR/half" "$object"
  refuses '中身を読めない: a.py' inventory "$R"
  refuses '中身を読めない: a.py' inventory "$R" --scope a.py
}

@test "一覧を途中で切っても、Python のエラーを出さない" {
  name="$(printf 'x%.0s' $(seq 200))"
  for i in $(seq 500); do : > "$R/$name$i"; done
  commit
  "$CMD" inventory "$R" 2> "$TEST_TMPDIR/err" | head -n 1 | grep -q '^# commit '
  cat "$TEST_TMPDIR/err"
  [ ! -s "$TEST_TMPDIR/err" ]
}

# --- check ---

# base: one 10-line file on GitHub, and a reading record that matches it.
base() {
  HTML="$TEST_TMPDIR/study.html"
  COV="$TEST_TMPDIR/coverage.tsv"
  URL="https://github.com/owner/repo"
  git -C "$R" remote add origin "$URL.git"
  lines a.py 10
  commit
  cov 'read\ta.py\t\n'
}

cov() { printf '%b' "$1" > "$COV"; }

# ref <data-ref> [path and fragment of the link]: one piece of evidence.
ref() {
  if [ -n "$URL" ]; then
    printf '<a class="ref" data-ref="%s" href="%s/blob/%s/%s">%s</a>\n' "$1" "$URL" "$SHA" "$2" "$1"
  else
    printf '<span class="ref" data-ref="%s">%s</span>\n' "$1" "$1"
  fi
}

CSP="<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'\">"

# page [html]: a page that passes. Its own evidence is line 14, the html starts at line 15.
page() {
  {
    printf '<!DOCTYPE html>\n<html lang="ja"><head><meta charset="utf-8">%s\n' "$CSP"
    printf '<meta name="repo-commit" content="%s">\n<meta name="repo-url" content="%s">\n' "$SHA" "$URL"
    printf '</head><body>\n'
    for id in summary map flows base reasons risks where unknown; do
      printf '<section id="%s"><h2>見出し</h2><p>本文</p></section>\n' "$id"
    done
    ref a.py:3 a.py#L3
    printf '%s\n' "${1:-}"
    printf '</body></html>\n'
  } > "$HTML"
}

# edit <sed expression>: change the page after it is written.
edit() { sed -e "$1" "$HTML" > "$HTML.new" && mv "$HTML.new" "$HTML"; }

check() { run "$CMD" check "$HTML" "$R" --coverage "$COV" "$@"; }

# clean [option...]: the check finds nothing.
clean() {
  check "$@"
  echo "$output"
  [ "$status" -eq 0 ] && [ "$output" = 'NG 0 件' ]
}

# ng <text> [option...]: the check finds one thing, and its line holds the text.
ng() {
  local text="$1"
  shift
  check "$@"
  echo "$output"
  [ "$status" -eq 3 ] || return 1
  [ "$(printf '%s\n' "$output" | grep -c '')" -eq 2 ] || return 1
  [ "$(printf '%s\n' "$output" | tail -n 1)" = 'NG 1 件' ] || return 1
  printf '%s\n' "$output" | head -n 1 | grep '^NG ' | grep -qF -- "$text"
}

@test "正しい HTML と記録は NG 0 件になる" {
  base
  page
  clean
}

@test "根拠は 1 行・範囲・ファイル全体のどれでもよい" {
  base
  page "$(
    ref a.py a.py
    ref a.py:1 a.py#L1
    ref a.py:10 a.py#L10
    ref a.py:1-10 a.py#L1-L10
    ref a.py:4-4 a.py#L4-L4
  )"
  clean
}

@test "commit に無いファイルの根拠は、手元にあっても NG になる" {
  base
  lines new.py 5
  lines src/b.py 5
  for bad in new.py:1 none.py none.py:1 ./a.py:1 a.py:5- a.py:1,3 src; do
    page "$(ref "$bad" a.py#L1)"
    ng "commit に無い: $bad"
  done
  page "<a class=\"ref\" href=\"$URL/blob/$SHA/a.py#L1\">x</a>"
  ng 'data-ref'
}

@test "ファイルの外の行・0 行目・逆順の範囲を指す根拠は NG になる" {
  base
  lines a.py 90
  page "$(ref a.py:11 a.py#L11)"
  ng 'a.py:11（10 行'
  page "$(ref a.py:9-11 a.py#L9-L11)"
  ng 'a.py:9-11（10 行'
  page "$(ref a.py:0 a.py#L0)"
  ng 'a.py:0（10 行'
  page "$(ref a.py:0-3 a.py#L0-L3)"
  ng 'a.py:0-3（10 行'
  page "$(ref a.py:5-3 a.py#L5-L3)"
  ng '逆'
}

@test "末尾に改行が無い最後の行は数え、空のファイルとバイナリには行が無い" {
  base
  printf '1\n2\n3' > "$R/tail.txt"
  lines empty 0
  printf 'a\0\nb\n' > "$R/logo.png"
  commit
  cov 'read\ta.py\t\nread\ttail.txt\t\nread\tempty\t\nunread\tlogo.png\t画像\n'
  page "$(
    ref tail.txt:3 tail.txt#L3
    ref empty empty
    ref logo.png logo.png
  )"
  clean
  page "$(ref tail.txt:4 tail.txt#L4)"
  ng 'tail.txt:4（3 行'
  page "$(ref empty:1 empty#L1)"
  ng 'empty:1（0 行'
  page "$(ref logo.png:1 logo.png#L1)"
  ng 'logo.png:1（0 行'
}

@test "シンボリックリンクの先は読まず、サブモジュールは根拠にできない" {
  base
  seq 50 > "$TEST_TMPDIR/outside"
  ln -s "$TEST_TMPDIR/outside" "$R/link"
  mkdir "$R/sub"
  git -C "$R" update-index --add --cacheinfo "160000,$SHA,sub"
  commit
  cov 'read\ta.py\t\nunread\tlink\tリンク\nunread\tsub\t別のリポジトリ\n'
  page "$(ref link:1 link#L1)"
  clean
  page "$(ref link:2 link#L2)"
  ng 'link:2（1 行'
  page "$(ref sub sub)"
  ng 'commit に無い: sub'
}

@test "根拠のリンクが決まった形と違えば NG になり、正しい形が出る" {
  base
  want="$URL/blob/$SHA/a.py#L3-L5"
  for href in "$URL/blob/$SHA/a.py#L3" "$URL/blob/$SHA/a.py" "$URL/blob/$SHA/b.py#L3-L5" \
    "$URL/blob/main/a.py#L3-L5" "$URL/blob/${SHA:0:12}/a.py#L3-L5" "$URL/tree/$SHA/a.py#L3-L5" \
    "https://github.com/owner/other/blob/$SHA/a.py#L3-L5" ''; do
    page "<a class=\"ref\" data-ref=\"a.py:3-5\" href=\"$href\">a.py:3-5</a>"
    ng "$want"
  done
  page '<a class="ref" data-ref="a.py:3-5">a.py:3-5</a>'
  ng "$want"
  for tag in '<span' "<span href=\"$want\""; do
    page "$tag class=\"ref\" data-ref=\"a.py:3-5\">a.py:3-5</span>"
    ng "$want"
  done
}

@test "空白・#・日本語・: を含むパスの根拠は、変換したリンクで通り、生のままなら NG になる" {
  base
  for f in 'a b.txt' 'c#1.txt' 'e:f.txt' '設計/図 1.md' 'R&D 100%?.txt'; do lines "$f" 5; done
  commit
  cov 'read\ta.py\t\nread\ta b.txt\t\nread\tc#1.txt\t\nread\te:f.txt\t\nread\t設計/図 1.md\t\nread\tR&D 100%?.txt\t\n'
  page "$(
    ref 'a b.txt:2' 'a%20b.txt#L2'
    ref 'c#1.txt:1-2' 'c%231.txt#L1-L2'
    ref 'e:f.txt:3' 'e%3Af.txt#L3'
    ref 'e:f.txt' 'e%3Af.txt'
    ref '設計/図 1.md:5' '%E8%A8%AD%E8%A8%88/%E5%9B%B3%201.md#L5'
    ref 'R&amp;D 100%?.txt:4' 'R%26D%20100%25%3F.txt#L4'
  )"
  clean
  page "$(ref 'a b.txt:2' 'a b.txt#L2')"
  ng 'a%20b.txt#L2'
  page "$(ref 'c#1.txt:1-2' 'c#1.txt#L1-L2')"
  ng 'c%231.txt#L1-L2'
  page "$(ref 'e:f.txt:3' 'e:f.txt#L3')"
  ng 'e%3Af.txt#L3'
  page "$(ref '設計/図 1.md:5' '設計/図 1.md#L5')"
  ng '%E8%A8%AD%E8%A8%88/%E5%9B%B3%201.md#L5'
}

@test "名前が :12 で終わるファイルは、行の指定でなく名前として読む" {
  base
  lines 'notes:12' 3
  commit
  cov 'read\ta.py\t\nread\tnotes:12\t\n'
  page "$(
    ref 'notes:12' 'notes%3A12'
    ref 'notes:12:2' 'notes%3A12#L2'
  )"
  clean
  page "$(ref 'notes:12:9' 'notes%3A12#L9')"
  ng 'notes:12:9（3 行'
}

@test "制御文字を含むパスは、棚卸しに出る形のまま記録と根拠に書く" {
  base
  lines "$(printf 'Icon\r')" 2
  commit
  printf 'read\ta.py\t\nread\t%s\t\n' 'Icon\x0d' > "$COV"
  page "$(ref 'Icon\x0d:1' 'Icon%0D#L1')"
  clean
}

@test "GitHub の remote が無ければ、リンクの無い span を根拠にする" {
  base
  git -C "$R" remote remove origin
  URL=''
  page "$(ref a.py:1-2)"
  clean
  page '<a class="ref" data-ref="a.py:1" href="https://github.com/owner/repo/blob/main/a.py#L1">a.py:1</a>'
  ng 'span'
}

@test "repo-commit が無い・省略形・枝の名前・リポジトリに無い commit なら NG になる" {
  base
  blob="$(git -C "$R" rev-parse HEAD:a.py)"
  for value in '' "${SHA:0:12}" main HEAD "$(printf '%040d' 0)" "$blob"; do
    page
    edit "s/name=\"repo-commit\" content=\"$SHA\"/name=\"repo-commit\" content=\"$value\"/"
    ng "repo-commit"
  done
  page
  edit '/repo-commit/d'
  ng 'repo-commit'
}

@test "検査は HTML に書かれた commit を読み、今の HEAD は見ない" {
  base
  page "$(ref a.py:10 a.py#L10)"
  lines a.py 2
  lines b.py 1
  commit
  clean
}

@test "repo-url が実際の remote と違えば NG になる" {
  base
  page
  edit 's|content="https://github.com/owner/repo"|content="https://github.com/owner/other"|'
  ng "$URL"
  page
  edit '/repo-url/d'
  ng 'repo-url'
}

@test "根拠が 1 件も無い HTML は NG になる" {
  base
  page "<!-- $(ref a.py:1 a.py#L1) -->"
  edit '14d'
  ng '根拠が 1 件も無い'
}

@test "決まった章が無い・空・見出しだけなら NG になる" {
  base
  for id in summary map flows base reasons risks where unknown; do
    page
    edit "/<section id=\"$id\">/d"
    ng "$id"
  done
  page
  edit '/id="map"/s|section|div|g'
  ng 'map'
  page
  edit '/id="map"/s|<h2>.*</p>||'
  ng 'map'
  page
  edit '/id="map"/s|<p>本文</p>||'
  ng 'map'
  page
  edit '/id="map"/s|本文| \&nbsp;　<!-- 本文 --><style>.a{}</style>|'
  ng 'map'
}

@test "図の文字だけの章と、中に小さな章を持つ章は空とみなさない" {
  base
  page
  edit '/id="map"/s|<p>本文</p>|<svg><text>箱</text></svg>|'
  clean
  page
  edit '/id="map"/s|<p>本文</p>|<section id="map-1"><h3>小見出し</h3><p>本文</p></section>|'
  clean
}

@test "行き先の無い # のリンクは NG、ページの先頭と日本語の id は通る" {
  base
  page '<a href="#nope">x</a>'
  ng '15 行目: リンク先の id が無い: #nope'
  page '<svg><use href="#gone"/></svg>'
  ng '#gone'
  page '<h3 id="図">x</h3><a href="#図">1</a><a href="#%E5%9B%B3">2</a><a href="#">3</a><a href="#top">4</a>'
  clean
}

@test "id の重なりは NG になる" {
  base
  page '<p id="x">1</p>
<svg><g id="x"/></svg>'
  ng '16 行目: id が重なる: x'
  page '<p id="map">1</p>'
  ng 'map'
}

@test "埋め残しの {{ は、本文・属性・コメントのどこにあっても NG になる" {
  base
  for html in '<p>{{NAME}}</p>' '<p title="{{NAME}}">x</p>' '<!-- {{NAME}} -->' '<p>{{</p>'; do
    page "$html"
    ng '15 行目'
  done
  page '<p>&#123;&#123; secrets.X }}</p>'
  clean
}

@test "外から読み込むものは NG になる" {
  base
  while IFS= read -r html; do
    page "$html"
    ng '15 行目: 外から読み込む'
  done <<'EOF'
<script src="https://x.example/a.js" integrity="sha384-AAAA" crossorigin="anonymous"></script>
<script src="data:text/javascript,1"></script>
<link rel="stylesheet" href="https://x.example/a.css">
<link rel="icon" href="icon.png">
<img src="https://x.example/a.png">
<img src="//x.example/a.png">
<img src="a.png">
<img src="data:image/png;base64,AAAA" srcset="https://x.example/a.png 2x">
<img src="data:image/png;base64,AAAA" srcset="data:image/png;base64,AAAA 1x, a.png 2x">
<iframe src="https://x.example/"></iframe>
<source srcset="https://x.example/a.webp">
<source src="https://x.example/a.mp4">
<object data="https://x.example/a.pdf"></object>
<embed src="https://x.example/a.pdf">
<video poster="https://x.example/a.png"></video>
<video src="https://x.example/a.mp4"></video>
<audio src="https://x.example/a.mp3"></audio>
<svg><image href="https://x.example/a.png"/></svg>
<svg><use xlink:href="https://x.example/a.svg#b"/></svg>
<svg><feImage href="https://x.example/a.png"/></svg>
<svg><script href="https://x.example/a.js" integrity="sha384-AAAA" crossorigin="anonymous"/></svg>
<base href="https://x.example/">
<style>@import "https://x.example/a.css";</style>
<style>@import url(https://x.example/a.css);</style>
<style>@font-face { font-family: x; src: url('https://x.example/a.woff2') }</style>
<style>.a { background: URL( "a.png" ) }</style>
<p style="background: url(https://x.example/a.png)">x</p>
EOF
}

@test "外から読み込む CSS は、style の中の行を示す" {
  base
  page '<style>
/* 1 行目
2 行目 */
.a { background: url(a.png) }
</style>'
  ng '18 行目: 外から読み込む'
}

@test "data: の画像・ページの中の url(#...)・引用したコード・外へのリンクは通る" {
  base
  page '<link rel="icon" href="data:,">
<style>
/* url(https://x.example/a) も @import も使わない */
.a { marker-end: url(#g); background: url("data:image/png;base64,AAAA") }
.b { fill: url( '"'"'#g'"'"' ) }
</style>
<img alt="" src="data:image/png;base64,AAAA" srcset="data:image/png;base64,AAAA 2x, data:image/png;base64,BBBB 3x">
<svg><defs><marker id="g"/></defs><path marker-end="url(#g)" fill="none"/><use href="#g"/><path style="marker-end: url(#g)"/></svg>
<pre><code>&lt;script src="https://x.example/a.js" integrity="sha384-AAAA" crossorigin="anonymous"&gt; .a { background: url(a.png) } @import "b"</code></pre>
<a href="https://x.example/">外のページ</a>'
  clean
}

@test "図の属性の外部読み込みと、無い id を指す url(#...) は NG になる" {
  base
  page '<svg><path fill="url(https://x.example/a.svg#p)"/></svg>'
  ng '15 行目: 外から読み込む'
  page '<svg><path style="marker-end: url(#nope)"/></svg>'
  ng '15 行目: リンク先の id が無い: #nope'
  page '<svg><path marker-end="url(#nope)"/></svg>'
  ng '15 行目: リンク先の id が無い: #nope'
}

@test "動くものと、https と # 以外へのリンクは NG になる" {
  base
  while read -r html; do
    page "$html"
    ng '15 行目: 動くもの'
  done <<'EOF'
<script>document.title = "x"</script>
<img alt="" src="data:image/png;base64,AAAA" onerror="x()">
<p OnClick="x()">x</p>
<iframe></iframe>
<div srcdoc="x">x</div>
<form action="https://x.example/"><p>x</p></form>
<svg><a href="#top"><animate attributeName="href" to="x"/></a></svg>
<a href="javascript:x()">x</a>
<a href=" java&#10;script:x()">x</a>
<a href="data:text/html,x">x</a>
<a href="http://x.example/">x</a>
<svg><a xlink:href="javascript:x()"><path/></a></svg>
EOF
  page "$(ref a.py:3 a.py#L3)<a href=\"javascript:x()\">x</a>"
  ng '15 行目: 動くもの'
}

@test "始まりのタグの間に HTML の空白でない文字があれば NG になる" {
  base
  for gap in $'\xe3\x80\x80' $'\xc2\xa0' $'\x0b' x; do
    for tag in '<html' '<head>' '<meta charset' '<meta http-equiv'; do
      page
      edit "s/$tag/$gap&/"
      ng 'Content-Security-Policy'
    done
  done
  page
  edit "s/<head>/ $(printf '\t')<head> /"
  clean
}

@test "同じ属性が 2 つあれば NG になり、ブラウザと同じく先の値を調べる" {
  base
  page '<a href="https://x.example/" href="javascript:x()">x</a>'
  ng '<a> の 2 つ目の href'
  page '<a href="javascript:x()" href="https://x.example/">x</a>'
  check
  echo "$output"
  [ "$status" -eq 3 ]
  printf '%s\n' "$output" | grep -qF '<a href="javascript:x()">'
}

@test "Content-Security-Policy が無い・違う・head の先頭に無ければ NG になる" {
  base
  page
  edit '/http-equiv/s/<meta http-equiv[^>]*>//'
  ng 'Content-Security-Policy'
  page
  edit "s/default-src 'none'/default-src */"
  check
  [ "$status" -eq 3 ]
  page
  edit 's|<head>|<head><style>.a{}</style>|'
  ng 'Content-Security-Policy'
  page
  edit 's|<head>|<head></head><body>|'
  ng 'Content-Security-Policy'
  page '<meta http-equiv="refresh" content="0;url=https://x.example/">'
  ng 'http-equiv'
}

@test "根拠の見える文字が data-ref と違えば NG になる" {
  base
  page "$(ref a.py:3 a.py#L3 | sed 's/>a.py:3</>b.py:99</')"
  ng '15 行目: 根拠の見える文字が data-ref と違う: b.py:99'
  page "$(ref a.py:3 a.py#L3 | sed 's/>a.py:3</><code>a.py<\/code>:3</')"
  clean
}

@test "根拠の印が無い、このリポジトリのファイルへのリンクは NG になる" {
  base
  page "<a href=\"$URL/blob/$SHA/gone.py#L999\">x</a>"
  ng '15 行目: 根拠のリンクに class="ref" が無い'
  page "<a href=\"$URL/pull/3\">PR</a> <a href=\"https://github.com/other/repo/blob/main/a.py\">x</a>"
  clean
}

# Built from pieces, so that this file holds nothing shaped like a key.
@test "鍵の形の文字は、種類と行だけを出して値は出さない" {
  base
  long="$(printf 'Ab1%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14)"
  while read -r kind value; do
    page "$(printf '<p>\n値は%sです\n</p>' "$value")"
    ng "16 行目: 鍵の形の文字がある: $kind"
    [ "$(printf '%s\n' "$output" | grep -cF -- "$value")" -eq 0 ]
  done <<EOF
AWS AKIA${long:0:0}ABCDEFGH12345678
AWS ASIA${long:0:0}ABCDEFGH12345678
GitHub ghp_$long
GitHub ghs_$long
GitHub github_pat_$long
sk- sk-$long
sk- sk-ant-api03-$long
Slack xoxb-$long
Slack xapp-$long
Slack hooks.slack.com/services/T${long:0:9}/B${long:0:9}/$long
AWS aws_secret_access_key=${long:0:40}
Google AIza${long:0:35}
Stripe sk_live_$long
GitLab glpat-$long
npm npm_${long:0:36}
JWT eyJ$long.eyJ$long.$long
EOF
  for kind in '' 'RSA ' 'OPENSSH ' 'ENCRYPTED '; do
    page "<pre>-----BEGIN ${kind}PRIVATE KEY-----</pre>"
    ng '15 行目: 鍵の形の文字がある: 秘密鍵'
  done
}

@test "鍵に似ただけの言葉は通る" {
  base
  page '<p>task-management-system-for-everyone と sk-SK と AKIA と ghp_ と xoxb- と PUBLIC KEY</p>'
  clean
}

@test "ほかの NG の行に入った鍵も、値は出さない" {
  base
  value="ghp_$(printf 'Ab1%.0s' 1 2 3 4 5 6 7 8 9 10 11 12)"
  page "<img src=\"https://x.example/a.png?k=$value\"><a class=\"ref\" data-ref=\"$value\">x</a>"
  check
  echo "$output"
  [ "$status" -eq 3 ]
  printf '%s\n' "$output" | grep -qF '外から読み込む'
  printf '%s\n' "$output" | grep -qF 'commit に無い'
  [ "$(printf '%s\n' "$output" | grep -cF -- "$value")" -eq 0 ]
}

@test "記録の抜け・知らないパス・2 回目のパス・知らない状態は NG になる" {
  base
  page
  cov ''
  ng 'coverage に無い: a.py'
  cov 'read\ta.py\t\nread\tb.py\t\n'
  ng 'coverage 2 行目: 棚卸しに無いパス: b.py'
  cov 'read\ta.py\t\nread\ta.py\t\n'
  ng 'coverage 2 行目: 2 回目のパス: a.py'
  cov 'done\ta.py\t\n'
  ng 'coverage 1 行目: 知らない状態: done'
}

@test "読まなかったファイルも、記録に無ければ NG になる" {
  base
  lines uv.lock 1
  commit
  page
  ng 'coverage に無い: uv.lock'
  cov 'read\ta.py\t\nunread\tuv.lock\tロックファイル\n'
  clean
}

@test "理由の無い unread と、全文を読むファイルの理由の無い skim は NG になる" {
  base
  page
  for status_and_note in 'unread\ta.py' 'unread\ta.py\t' 'unread\ta.py\t  ' 'skim\ta.py\t'; do
    cov "$status_and_note\n"
    ng 'coverage 1 行目: 理由が無い'
  done
  for status_and_note in 'unread\ta.py\t長い' 'skim\ta.py\t長い' 'read\ta.py'; do
    cov "$status_and_note\n"
    clean
  done
}

@test "概要だけ見ればよいファイルの skim には、理由が要らない" {
  base
  bytes big.csv 20481
  commit
  page
  cov 'read\ta.py\t\nskim\tbig.csv\t\n'
  clean
}

@test "記録の # の行・空行・Windows の改行は読み飛ばす" {
  base
  page
  cov '# read\tb.py\t\r\n\r\n\nread\ta.py\t\r\n'
  clean
}

@test "--scope を付けると記録はその範囲だけを求め、根拠は範囲の外も指せる" {
  base
  lines docs/b.md 3
  commit
  cov 'read\tdocs/b.md\t\n'
  page
  clean --scope docs
  ng 'coverage に無い: a.py'
  cov 'read\tdocs/b.md\t\nread\ta.py\t\n'
  ng '棚卸しに無いパス: a.py' --scope docs
}

@test "開けない入力は、理由を出して 2 で終わる" {
  base
  page
  refuses '開けない' check "$TEST_TMPDIR/none.html" "$R" --coverage "$COV"
  refuses '開けない' check "$TEST_TMPDIR" "$R" --coverage "$COV"
  refuses '開けない' check "$HTML" "$R" --coverage "$TEST_TMPDIR/none.tsv"
  refuses 'git リポジトリとして開けない' check "$HTML" "$TEST_TMPDIR" --coverage "$COV"
  refuses 'ファイルが 1 つも無い' check "$HTML" "$R" --coverage "$COV" --scope nope
}

@test "標準の Python 3.9 が読めない HTML は、行を示して 2 で終わる" {
  /usr/bin/python3 -c 'import sys; sys.exit(sys.version_info >= (3, 10))' || skip "標準の Python が 3.9 でない"
  base
  page '<p>
<![x[y]]></p>'
  run /usr/bin/python3 "$CMD" check "$HTML" "$R" --coverage "$COV"
  echo "$output"
  [ "$status" -eq 2 ]
  printf '%s\n' "$output" | grep -qF 'HTML の 16 行目を読めない'
}

@test "見つけた数だけ NG の行が 1 件 1 行で出て、最後の件数と合う" {
  base
  page '<p>{{A}}</p><a href="#nope">x</a><img srcset="a.png 1x,
    b.png 2x">'
  cov 'unread\ta.py\t\nread\tb.py\t\n'
  check
  echo "$output"
  [ "$status" -eq 3 ]
  [ "$(printf '%s\n' "$output" | tail -n 1)" = 'NG 5 件' ]
  [ "$(printf '%s\n' "$output" | grep -c '^NG ')" -eq 6 ]
  [ "$(printf '%s\n' "$output" | grep -c '')" -eq 6 ]
}

@test "macOS の標準の Python でも同じ結果になる" {
  [ -x /usr/bin/python3 ] || skip "標準の Python が無い"
  base
  lines '設計/図 1.md' 3
  commit
  page '<p>{{A}}</p><img src="a.png">'
  "$CMD" inventory "$R" > "$TEST_TMPDIR/want"
  /usr/bin/python3 "$CMD" inventory "$R" | diff "$TEST_TMPDIR/want" -
  "$CMD" check "$HTML" "$R" --coverage "$COV" > "$TEST_TMPDIR/want" || true
  grep -qxF 'NG 3 件' "$TEST_TMPDIR/want"
  run /usr/bin/python3 "$CMD" check "$HTML" "$R" --coverage "$COV"
  [ "$status" -eq 3 ]
  printf '%s\n' "$output" | diff "$TEST_TMPDIR/want" -
}
