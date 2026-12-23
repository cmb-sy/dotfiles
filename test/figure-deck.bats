#!/usr/bin/env bats
# figure-deck: スライドの部品と、崩れを見つける検査。PowerPoint を動かす PDF 化はここでは試さない。

load "helpers/common"

setup() {
  make_tmpdir
  SK="$REPO_DIR/claude/skills/figure-deck"
  CMD="$SK/scripts/figure-deck"
  fonts="${FIGURE_DECK_FONTS:-/Applications/Microsoft PowerPoint.app/Contents/Resources/DFonts}"
  [ -f "$fonts/YuGothB.ttc" ] || skip "游ゴシックが無い"
  command -v uv >/dev/null || skip "uv が無い"
}

teardown() { cd "$REPO_DIR" && rm -rf "$TEST_TMPDIR"; }

# Writes a one-page deck whose body is $1 and builds it.
deck() {
  printf 'def build(d):\n    p = d.page("章", "題", key="a")\n    %s\n' "$1" > "$TEST_TMPDIR/t.py"
  run "$CMD" "$TEST_TMPDIR/t.py" --no-pdf
}

@test "崩れの無いページは 0 で終わり pptx ができる" {
  deck 'p.box(60, 120, 200, 60, "見出し", "本文")'
  [ "$status" -eq 0 ]
  [ -s "$TEST_TMPDIR/t.pptx" ]
}

@test "枠からはみ出す文字を見つける" {
  deck 'p.box(60, 120, 80, 30, "見出し", "とても長い本文がここに入って枠に収まらない")'
  [ "$status" -eq 3 ]
  echo "$output" | grep -qF '枠からはみ出す'
}

@test "重なる文字を見つける" {
  deck 'p.text(60, 120, 200, 20, "一つめの文"); p.text(70, 124, 200, 20, "二つめの文")'
  [ "$status" -eq 3 ]
  echo "$output" | grep -qF '文字どうしが重なる'
}

@test "文字を横切る矢印を見つけ、塗りの札が上にあれば通す" {
  deck 'p.text(60, 120, 200, 20, "横切られる文"); p.arrow((50, 128), (300, 128))'
  [ "$status" -eq 3 ]
  echo "$output" | grep -qF '文字を横切る'
  deck 'p.arrow((50, 128), (300, 128)); p.pill(100, 116, 90, 24, "札")'
  [ "$status" -eq 0 ]
}

@test "ページの外と、半端に重なる箱を見つける" {
  deck 'p.box(900, 120, 100, 40); p.box(60, 200, 100, 40); p.box(120, 220, 100, 40)'
  [ "$status" -eq 3 ]
  echo "$output" | grep -qF 'ページの外に出る'
  echo "$output" | grep -qF '図形どうしが重なる'
}

@test "ページ番号は key から決まり、無い key と手書きの無いページは拒む" {
  deck 'p.text(60, 120, 300, 20, "[[a]] を見る")'
  [ "$status" -eq 0 ]
  unzip -p "$TEST_TMPDIR/t.pptx" ppt/slides/slide1.xml | grep -qF 'p.1 を見る'
  deck 'p.text(60, 120, 300, 20, "[[b]] を見る")'
  [ "$status" -eq 1 ]
  deck 'p.table(60, 120, [200], ["参照"], [["p.9 を見る"]])'
  [ "$status" -eq 3 ]
  echo "$output" | grep -qF 'p.9'
}

@test "斜めの矢印・列のそろわない表・知らない style は理由を出して止まる" {
  deck 'p.arrow((60, 120), (100, 160))'
  [ "$status" -eq 1 ]
  echo "$output" | grep -qF '水平か垂直'
  deck 'p.table(60, 120, [100, 100], ["a", "b"], [["1"]])'
  [ "$status" -eq 1 ]
  deck 'p.box(60, 120, 100, 40, style="rainbow")'
  [ "$status" -eq 1 ]
}

# ng <body> <expected message>
ng() {
  deck "$1"
  echo "$output"
  [ "$status" -eq 3 ] || return 1
  echo "$output" | grep -qF "$2"
}

@test "囲みの枠が文字を横切るのを見つける" {
  ng 'p.frame(300, 120, 90, 160, "AWS"); p.text(290, 200, 120, 20, "承認を進める処理")' 'の枠が文字を横切る'
}

@test "矢印がページの外に出る・箱に隠れるのを見つける" {
  ng 'p.arrow((60, 400), (1100, 400))' '矢印がページの外に出る'
  ng 'p.arrow((60, 200), (300, 200)); p.box(280, 180, 100, 40)' '矢印の端が図形に隠れる'
}

@test "矢印がアイコンを貫くのと、アイコンどうしの重なりを見つける" {
  [ -f "${FIGURE_DECK_CACHE:-$HOME/.cache/figure-deck}/aws-icons.zip" ] || skip "アイコンが未取得"
  ng 'p.icon("lambda", 200, 180); p.arrow((100, 198), (400, 198))' '矢印がアイコンを貫く'
  ng 'p.icon("lambda", 200, 180); p.icon("s3", 200, 180)' '図形どうしが重なる'
}

@test "箱の素通りと、範囲の外の部品は注意になる" {
  deck 'p.box(200, 180, 100, 40); p.arrow((100, 200), (400, 200)); p.box(70, 490, 100, 30)'
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF '素通り'
  echo "$output" | grep -qF '範囲'
}

@test "2**10 はそのまま出て、http.200 はページ番号と見なさない" {
  deck 'p.text(60, 120, 400, 20, "計算は 2**10 と 3**5、http.200")'
  [ "$status" -eq 0 ]
  unzip -p "$TEST_TMPDIR/t.pptx" ppt/slides/slide1.xml | grep -qF '計算は 2**10 と 3**5、http.200'
}

@test "空の一覧・長さの無い矢印・知らない align は理由を出して止まる" {
  for body in 'p.cards(60, 120, 400, 60, [])' 'p.arrow((60, 120), (60, 120))' \
    'p.text(60, 120, 100, 20, "a", align="centre")' 'p.text(60, 120, 100, 20, "a", color="blue")'; do
    deck "$body"
    [ "$status" -eq 1 ]
    echo "$output" | grep -q '^figure-deck: '
  done
}

@test "作業フォルダの uv.toml と同名の Python ファイルを拾わない" {
  mkdir "$TEST_TMPDIR/cwd"
  printf 'これは壊れた設定\n' > "$TEST_TMPDIR/cwd/uv.toml"
  for m in icons pptx kit; do
    printf 'open("%s/hijacked", "w").close()\n' "$TEST_TMPDIR" > "$TEST_TMPDIR/cwd/$m.py"
  done
  printf 'def build(d):\n    d.page("章", "題")\n' > "$TEST_TMPDIR/cwd/t.py"
  cd "$TEST_TMPDIR/cwd"
  run "$CMD" t.py --no-pdf
  [ "$status" -eq 0 ]
  if [ -f "${FIGURE_DECK_CACHE:-$HOME/.cache/figure-deck}/aws-icons.zip" ]; then
    run "$CMD" --icons lambda
    [ "$status" -eq 0 ]
  fi
  [ ! -e "$TEST_TMPDIR/hijacked" ]
}

@test "使い方の誤りは 2 で終わる" {
  run "$CMD"
  [ "$status" -eq 2 ]
  run "$CMD" "$TEST_TMPDIR/t.txt"
  [ "$status" -eq 2 ]
}

@test "parts.md は公開している部品をすべて挙げる" {
  missing=0
  for name in $(sed -n 's/^    def \([a-z][a-z]*\)(self.*/\1/p' "$SK/scripts/kit.py" | sort -u); do
    case "$name" in height|icon|tag) continue ;; esac
    hits=$(grep -cE "(\`|\.)$name\(" "$SK/references/parts.md") || hits=0
    if [ "$hits" -eq 0 ]; then echo "NOT IN parts.md: $name"; missing=$((missing + 1)); fi
  done
  [ "$missing" -eq 0 ]
}

@test "見本は NG なしで組める" {
  [ -f "${FIGURE_DECK_CACHE:-$HOME/.cache/figure-deck}/aws-icons.zip" ] || skip "アイコンが未取得"
  cp "$SK/examples/sample.py" "$TEST_TMPDIR/sample.py"
  run "$CMD" "$TEST_TMPDIR/sample.py" --no-pdf
  echo "$output"
  [ "$status" -eq 0 ]
}
