#!/usr/bin/env bats
# make-artifacts: スライドの部品と、崩れを見つける検査。Chrome で画像にするところと、artifact に送るところはここでは試さない。

load "helpers/common"

setup() {
  make_tmpdir
  SK="$REPO_DIR/claude/skills/make-artifacts"
  CMD="$SK/scripts/make-artifacts"
  cache="${MAKE_ARTIFACTS_CACHE:-$HOME/.cache/make-artifacts}"
  [ -f "$cache/NotoSansJP.ttf" ] || skip "Noto Sans JP が未取得"
  command -v uv >/dev/null || skip "uv が無い"
}

teardown() { cd "$REPO_DIR" && rm -rf "$TEST_TMPDIR"; }

# Writes a one-page deck whose body is $1 and builds it.
deck() {
  rm -rf "$TEST_TMPDIR"/t-*
  printf 'def build(d):\n    p = d.page("章", "題", key="a")\n    %s\n' "$1" > "$TEST_TMPDIR/t.py"
  run "$CMD" "$TEST_TMPDIR/t.py" --no-images
}

@test "崩れの無いページは 0 で終わり artifact のファイルができる" {
  deck 'p.box(60, 120, 200, 60, "見出し", "本文")'
  [ "$status" -eq 0 ]
  [ -s "$(echo "$TEST_TMPDIR"/t-*/project/deck.json)" ]
  [ -s "$(echo "$TEST_TMPDIR"/t-*/project/deck.css)" ]
  [ -s "$(echo "$TEST_TMPDIR"/t-*/project/slides/a.html)" ]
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
  cat "$TEST_TMPDIR"/t-*/project/slides/a.html | grep -qF 'p.1 を見る'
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
  [ -f "$cache/aws-icons.zip" ] || skip "アイコンが未取得"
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
  cat "$TEST_TMPDIR"/t-*/project/slides/a.html | grep -qF '計算は 2**10 と 3**5、http.200'
}

@test "空の一覧・長さの無い矢印・知らない align は理由を出して止まる" {
  for body in 'p.cards(60, 120, 400, 60, [])' 'p.arrow((60, 120), (60, 120))' \
    'p.text(60, 120, 100, 20, "a", align="centre")' 'p.text(60, 120, 100, 20, "a", color="purple")'; do
    deck "$body"
    [ "$status" -eq 1 ]
    echo "$output" | grep -q '^make-artifacts: '
  done
}

@test "作業フォルダの uv.toml と同名の Python ファイルを拾わない" {
  mkdir "$TEST_TMPDIR/cwd"
  printf 'これは壊れた設定\n' > "$TEST_TMPDIR/cwd/uv.toml"
  for m in icons PIL kit; do
    printf 'open("%s/hijacked", "w").close()\n' "$TEST_TMPDIR" > "$TEST_TMPDIR/cwd/$m.py"
  done
  printf 'def build(d):\n    d.page("章", "題")\n' > "$TEST_TMPDIR/cwd/t.py"
  cd "$TEST_TMPDIR/cwd"
  run "$CMD" t.py --no-images
  [ "$status" -eq 0 ]
  if [ -f "$cache/aws-icons.zip" ]; then
    run "$CMD" --icons lambda
    [ "$status" -eq 0 ]
  fi
  [ ! -e "$TEST_TMPDIR/hijacked" ]
}

@test "本文の HTML はタグにならず、文字のまま出る" {
  deck 'p.box(60, 120, 400, 60, "<script>x</script>", "a & b <b>c</b>")'
  [ "$status" -eq 0 ]
  cat "$TEST_TMPDIR"/t-*/project/slides/a.html > "$TEST_TMPDIR/a"
  [ "$(grep -c '<script' "$TEST_TMPDIR/a")" -eq 0 ]
  grep -qF '&lt;script&gt;x' "$TEST_TMPDIR/a"
  grep -qF 'a &amp; b &lt;b&gt;c' "$TEST_TMPDIR/a"
}

@test "deck.json のページの並びは、書いた順でファイルとそろう" {
  printf 'def build(d):\n    d.page("章", "二", key="z")\n    d.page("章", "一", key="b")\n' > "$TEST_TMPDIR/t.py"
  run "$CMD" "$TEST_TMPDIR/t.py" --no-images
  [ "$status" -eq 0 ]
  cd "$TEST_TMPDIR"/t-*/project
  [ "$(jq -r '.order | join(",")' deck.json)" = "z,b" ]
  for id in $(jq -r '.order[]' deck.json); do grep -qF "<section id=\"$id\"" "slides/$id.html" || return 1; done
}

@test "ファイル名がぶつかる key は拒む" {
  for keys in 'a A' 'page-2 b' 'cover b'; do
    set -- $keys
    printf 'def build(d):\n    d.page("章", "一", key="%s")\n    d.page("章", "二", key="%s")\n' "$1" "$2" > "$TEST_TMPDIR/t.py"
    run "$CMD" "$TEST_TMPDIR/t.py" --no-images
    [ "$status" -eq 1 ]
    echo "$output" | grep -qF 'key'
  done
}

@test "背景に埋もれる文字は NG、交わる矢印は注意、短すぎる矢印は止まる" {
  ng 'p.text(60, 120, 200, 20, "白い文字", color="white")' '背景に埋もれる'
  ng 'p.box(60, 120, 200, 60, style="solid"); p.text(70, 130, 100, 20, "緑の文字", color="main")' '背景に埋もれる'
  deck 'p.box(60, 120, 200, 60, style="solid"); p.text(70, 130, 100, 20, "白い文字", color="white")'
  [ "$status" -eq 0 ]
  deck 'p.arrow((100, 200), (300, 200)); p.arrow((200, 150), (200, 300))'
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF '矢印どうしが交わる'
  deck 'p.arrow((100, 200), (103, 200))'
  [ "$status" -eq 1 ]
}

@test "番号の文字もエスケープする" {
  deck 'p.num(300, 200, "<")'
  cat "$TEST_TMPDIR"/t-*/project/slides/a.html | grep -qF '>&lt;</p>'
}

@test "控えがあれば、作った時刻を最初の値のままにする" {
  echo '{"createdAt": "2026-01-02T03:04:05Z"}' > "$TEST_TMPDIR/t.artifact.json"
  deck 'p.text(60, 120, 100, 20, "a")'
  [ "$(jq -r .createdOnFiles.at "$TEST_TMPDIR"/t-*/project/deck.json)" = "2026-01-02T03:04:05Z" ]
}

@test "行の終わりの空白を幅に数えない" {
  # 「後の 2 つは」の 2 の後ろで折れる本文
  deck 'p.cards(60, 120, 840, 0, [("a", "列を消す、生年の列、月に丸める。後の 2 つは、短いコードを書かせる形で通った"), ("b", "c"), ("d", "e")])'
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "棒グラフは 0 を棒なしで出し、全部 0 でも組め、負の値と空の一覧は止まる" {
  deck 'p.bars(60, 120, 840, [("前", 20.1, "20.1%"), ("無し", 0, "0%"), ("今", 0.5, "0.5%", "on")])'
  [ "$status" -eq 0 ]
  [ "$(grep -o 'class="track' "$TEST_TMPDIR"/t-*/project/slides/a.html | wc -l)" -eq 2 ]
  deck 'p.bars(60, 120, 840, [("無し", 0, "0%")])'
  [ "$status" -eq 0 ]
  for body in 'p.bars(60, 120, 840, [("負", -1, "-1%")])' 'p.bars(60, 120, 840, [])' 'p.stats(60, 120, 840, [])' \
    'p.bars(60, 120, 840, [("a", 1, "1", "blue")])' 'p.bars(60, 120, 840, [("a", 2, "2")], top=1)' \
    'p.bars(60, 120, 40, [("a", 1, "1")])' 'p.bars(60, 120, 840, [("a", 1)])' \
    'p.bars(60, 120, 840, [("a", "20.1%", "20.1%")])' 'p.bars(60, 120, 840, [("a", 1, "1")], top="100")' \
    'p.stats(60, 120, 840, [("35 件",)])' 'p.stats(60, 120, 840, ["35"])' 'p.cards(60, 120, 840, 0, [("題",)])' \
    'p.flow(60, 120, 840, 60, ["題"])' 'p.asks(120, [("題",)])'; do
    deck "$body"
    echo "$body: $output"
    [ "$status" -eq 1 ]
    echo "$output" | grep -q '^make-artifacts: p.1: [^ -~]'
  done
}

@test "数字の列は右にそろい、範囲の外の列は止まる" {
  deck 'p.table(60, 120, [200, 100], ["a", "b"], [["c", "1"]], num=[1])'
  [ "$status" -eq 0 ]
  [ "$(grep -o 'class="right"' "$TEST_TMPDIR"/t-*/project/slides/a.html | wc -l)" -eq 2 ]
  for arg in num hl bad; do
    deck "p.table(60, 120, [200, 100], ['a', 'b'], [['c', '1']], $arg=[2])"
    [ "$status" -eq 1 ]
    echo "$output" | grep -qF '表に無い列'
  done
}

@test "下が大きく空いたページは注意になり、部品の無いページでは言わない" {
  deck 'p.box(60, 120, 200, 60, "見出し", "本文")'
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF '下が大きく空く'
  deck 'p.box(60, 120, 200, 320, "見出し", "本文")'
  echo "$output" | grep -qF '下が大きく空く'
  deck 'p.box(60, 120, 200, p.floor - 120, "見出し", "本文")'
  [ "$(echo "$output" | grep -cF '下が大きく空く')" -eq 0 ]
  deck 'pass'
  [ "$(echo "$output" | grep -cF '下が大きく空く')" -eq 0 ]
}

@test "注釈のあるページの floor は注釈の線より上になり、そこまで届けば空きと言わない" {
  printf 'def build(d):\n    p = d.page("章", "題", "一\\n二\\n三", key="a")\n    p.box(60, 120, 200, p.floor - 120, "見出し")\n' > "$TEST_TMPDIR/t.py"
  run "$CMD" "$TEST_TMPDIR/t.py" --no-images
  echo "$output"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF '注意 0 件'
}

@test "表は h= まで行を等しく広げ、文字に足りない h= では縮まない" {
  deck 'y = p.table(60, 120, [300, 300], ["a", "b"], [["c", "d"]], h=300); p.text(60, y + 10, 300, 18, f"下端 {y:.0f}")'
  [ "$status" -eq 0 ]
  cat "$TEST_TMPDIR"/t-*/project/slides/a.html | grep -qF '下端 420'
  [ "$(grep -oE 'padding:[0-9.]+px 16px' "$TEST_TMPDIR"/t-*/project/slides/a.html | sort -u | wc -l)" -eq 1 ]
  deck 'y = p.table(60, 120, [300, 300], ["a", "b"], [["c", "d"]], h=1); p.text(60, y + 10, 300, 18, f"下端 {y:.0f}")'
  cat "$TEST_TMPDIR"/t-*/project/slides/a.html | grep -qF '下端 176'
}

@test "図の番号の抜けは注意になり、続いた番号と数量の札は通す" {
  for body in 'p.num(100, 200, 3); p.num(200, 200, 4)' 'p.pill(60, 200, 100, 24, "3 登録")' 'p.num(100, 200, 1); p.pill(160, 200, 100, 24, "3 登録")'; do
    deck "$body"
    echo "$output" | grep -qF '番号が 1 から続いていない' || return 1
  done
  for body in 'p.steps(60, 120, 300, ["a", "b"]); p.num(500, 200, 2)' 'p.pill(60, 200, 100, 24, "3 件")' \
    'p.pill(60, 200, 100, 24, "1 照会"); p.pill(260, 200, 100, 24, "2 登録")' 'p.asks(120, [("題", "理由")] * 3)'; do
    deck "$body"
    [ "$(echo "$output" | grep -cF '番号が 1 から')" -eq 0 ] || return 1
  done
}

@test "判断のお願いは 7 件でも重ならない" {
  deck 'p.asks(100, [("題", "理由")] * 7)'
  echo "$output"
  [ "$status" -eq 0 ]
}

# cover <title> <points>: builds a deck that is only a cover.
cover() {
  rm -rf "$TEST_TMPDIR"/t-*
  printf 'def build(d):\n    d.cover("会議", "%s", "前置きの文", %s, "担当")\n' "$1" "$2" > "$TEST_TMPDIR/t.py"
  run "$CMD" "$TEST_TMPDIR/t.py" --no-images
  echo "$output"
}

@test "表紙の論点は、文字列・一覧・無しのどれでも組める" {
  for points in '"論点: 一つめ、二つめ"' '["一つめ", "二つめ", "三つめ"]' '""'; do
    cover "題" "$points"
    [ "$status" -eq 0 ]
  done
  cover "題" '["一つめ", "二つめ", "三つめ"]'
  grep -qF '>二つめ</p>' "$TEST_TMPDIR"/t-*/project/slides/cover.html
}

@test "長い題は、表紙でほかの文に重ならず、中面では NG になる" {
  long="$(printf '題%.0s' {1..60})"
  cover "$long" '["一つめ"]'
  [ "$status" -eq 0 ]
  # In order: kicker, title, lead, byline. Each must end above the next.
  grep -E '<(h1|p) style="left:120px' "$TEST_TMPDIR"/t-*/project/slides/cover.html |
    perl -ne '/top:([\d.]+)px;.*?height:([\d.]+)px/ or die; die "重なる: $_" if $1 < $low - 0.2; $low = $1 + $2; $n++;
      END { $? ||= $n != 4 }'
  cover "$long$long$long" '["一つめ"]'
  [ "$status" -eq 3 ]
  echo "$output" | grep -qF '文字どうしが重なる'
  printf 'def build(d):\n    d.page("章", "%s")\n' "$long" > "$TEST_TMPDIR/t.py"
  run "$CMD" "$TEST_TMPDIR/t.py" --no-images
  [ "$status" -eq 3 ]
}

@test "表紙に足した暗い文字は、背景に埋もれると分かる" {
  printf 'def build(d):\n    p = d.cover("会議", "題", "文")\n    p.text(60, 400, 200, 20, "足した文")\n' > "$TEST_TMPDIR/t.py"
  run "$CMD" "$TEST_TMPDIR/t.py" --no-images
  [ "$status" -eq 3 ]
  echo "$output" | grep -qF '背景に埋もれる'
}

@test "塗りの無い表のセルは、後ろの矢印と濃い箱を隠さない" {
  ng 'p.arrow((40, 157), (890, 157)); p.table(60, 120, [300, 300], ["見出し", "見出し"], [["項目の名前", "あ"], ["b", "c"]])' \
    '矢印が文字を横切る'
  ng 'p.box(60, 220, 840, 120, style="solid"); p.table(60, 230, [300, 300], ["a", "b"], [["c", "d"]])' '背景に埋もれる'
  for style in card soft; do
    deck "p.box(60, 220, 840, 200, style='$style'); p.table(70, 230, [300, 300], ['a', 'b'], [['c', 'd']], hl=[1])"
    echo "$output"
    [ "$status" -eq 0 ]
  done
}

@test "大きな数字・棒グラフ・表の線が、文字を横切るのを見つける" {
  ng 'p.heading(60, 100, "見出しの文"); p.stats(60, 111, 840, [("12", "数")])' '線が文字を横切る'
  ng 'p.text(60, 120, 300, 20, "棒の軸に切られる文"); p.bars(60, 100, 840, [("名前", 1, "1"), ("名", 1, "1")], name_w=80)' \
    '軸が文字を横切る'
  ng 'p.text(60, 120, 300, 20, "表の上の線に切られる文"); p.table(60, 129, [300], ["見出し"], [["a"]])' '線が文字を横切る'
}

@test "枠線のある箱は、枠の分だけ余白を減らし、文字の幅を隣とそろえる" {
  deck 'p.cards(60, 100, 762.4, 0, [("題", "一二三四五六七八九十甲乙", s) for s in ("card", "none", "later", "plain")])'
  [ "$status" -eq 0 ]
  html="$(cat "$TEST_TMPDIR"/t-*/project/slides/a.html)"
  echo "$html"
  echo "$html" | grep -E 'class="b card"' | grep -qF 'padding:24px 24px'
  for style in none later plain; do
    echo "$html" | grep -E "class=\"b $style\"" | grep -qF 'padding:22px 22px'
  done
}

@test "判断のお願いは文字に合う高さになり、h= を渡すと広がる" {
  deck 'y = p.asks(120, [("題", "理由")] * 3); p.text(60, y + 10, 300, 18, f"下端 {y:.0f}")'
  [ "$status" -eq 0 ]
  cat "$TEST_TMPDIR"/t-*/project/slides/a.html | grep -qF '下端 301'
  deck 'y = p.asks(120, [("題", "理由")] * 3, h=84); p.text(60, y + 10, 300, 18, f"下端 {y:.0f}")'
  cat "$TEST_TMPDIR"/t-*/project/slides/a.html | grep -qF '下端 388'
}

@test "棒グラフは w の中に収まり、表示が入らなければ NG になる" {
  deck 'p.bars(60, 120, 400, [("a", 2, "2 件"), ("b", 1, "とても長い表示の文", "on")])'
  [ "$status" -eq 0 ]
  # Every part from y = 120 down to the page number ends by x = 60 + 400 points, in pixels.
  perl -ne 'if (/left:([\d.]+)px; top:([\d.]+)px; width:([\d.]+)px/ && $2 >= 240 && $2 < 900) { $n++; die "はみ出す: $_" if $1 + $3 > 920.5 }
    END { $? ||= !$n }' "$TEST_TMPDIR"/t-*/project/slides/a.html
  ng 'p.bars(60, 120, 200, [("a", 1, "とても長い表示の文をここに書いてみる")])' '枠からはみ出す'
}

@test "表紙の題は、自分で入れた改行の後ろが短くても小さくしない" {
  cover '貸出の\n改修' '["一つめ"]'
  [ "$status" -eq 0 ]
  grep -F '<h1' "$TEST_TMPDIR"/t-*/project/slides/cover.html | grep -qF 'font-size:104px'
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

@test "見本は NG も注意も無しで組める" {
  [ -f "$cache/aws-icons.zip" ] || skip "アイコンが未取得"
  cp "$SK/examples/sample.py" "$TEST_TMPDIR/sample.py"
  run "$CMD" "$TEST_TMPDIR/sample.py" --no-images
  echo "$output"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF '注意 0 件'
}

@test "手順は既定で聞かず、--ask のときだけ承認を待つ" {
  grep -qF -- '--ask' "$SK/SKILL.md"
  [ "$(grep -cF '資料ごとに毎回聞く' "$SK/SKILL.md")" -eq 0 ]
  [ "$(grep -cF '次の 3 つを聞く' "$SK/SKILL.md")" -eq 0 ]
  grep -qF 'references/update.md' "$SK/SKILL.md"
  for word in edit_version of_type createdAt '`keep`'; do grep -qF "$word" "$SK/references/update.md"; done
  [ "$(grep -cF '取り込めないとき' "$SK/references/update.md")" -eq 0 ]
}

@test "CLAUDE.md の承認と経路の問いは、make-artifacts を例外にしている" {
  CM="$REPO_DIR/claude/CLAUDE.md"
  sed -n '/^\*\*問わずに進める場合\*\*/,/^\*\*「いきなり実装」/p' "$CM" | grep -F 'make-artifacts' | grep -qF 'writing-plans は挟まない'
  sed -n '/^# 外向き操作の承認ゲート/,/^# マルチエージェント/p' "$CM" | grep -qF 'make-artifacts'
}

@test "資料を渡したあと、issue へのリンクは OK を待ってから貼る" {
  grep -qF 'gh issue comment' "$SK/SKILL.md"
  grep -qF 'OK の返事が来るまで貼らない' "$SK/SKILL.md"
  grep -qF '"issueLink": "asked"' "$SK/SKILL.md"
  grep -qF -- '--body-file' "$SK/SKILL.md"
}

purpose() { sed -n '/^## 0\. 用途を選んでもらう/,/^## 1\. /p' "$SK/SKILL.md"; }

@test "用途は最初に 1 回だけ選んでもらい、分かっているときと直すときは聞かない" {
  purpose | grep -qF 'AskUserQuestion'
  for flag in --study --share; do purpose | grep -qF -- "$flag"; done
  purpose | grep '^- 出した資料を直すとき' | grep -qF '聞かない'
  purpose | grep -qF '`purpose`'
}

@test "理解用は省かず専門的に、共有用は仕組みを省いて報告にする" {
  purpose | sed -n '/^### 理解用/,/^### 共有用/p' | grep -qF '原稿の内容を省かない'
  purpose | sed -n '/^### 共有用/,$p' | grep -qF '仕組みの説明は載せない'
}

@test "同じ題の理解用と共有用は、置き場所が分かれる" {
  purpose | grep -qF '<題>-理解用'
}

@test "CLAUDE.md は、理解用の資料の解説を例外にしている" {
  grep '^- 学習向けの解説は書かない' "$REPO_DIR/claude/CLAUDE.md" | grep -qF 'make-artifacts の理解用'
}
