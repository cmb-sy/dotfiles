# 部品と座標

`<題>.py` に `def build(d):` を書く。`d` に型を足し、返ったページに部品を置く。`build` はページ番号を決めるために 2 回呼ばれるので、中でファイルを書き換えない。

## 座標

- 単位は pt。ページは 960 x 540、左上が (0, 0)。artifact では 1pt が 2px になる
- 中身は x = 60〜900、y = 100〜470 に置く。`highlight` は y = 120 から
- 中身の下端から注釈の線（無ければ y = 480）まで 100 を超えて空くと、検査で `注意` になる。図を広げるか、文字を大きくする
- 注釈が 3 行あると、上端は y = 470 あたりまで上がる
- 囲み（`frame`）→ 矢印 → 中の部品の順に置く。後に置いたものが上に来る

## 文字

- `**太字**`、改行は `\n`。`**` の外側に英数字が付くと太字にならず、そのまま出る（`2**10` など）
- `text` は `size=`・`bold=`・`color=`・`align=`（left / center / right）を取る。`color=` は `main`（緑）・`deep`（濃い緑）・`text`・`mute`・`red`・`white`・`faint`。`box` は `align=`・`anchor=`（top / middle）を取る
- 12pt より小さい文字は検査で NG になる
- `[[key]]` は `p.4`、`[[a..b]]` は `p.4–7` になる。ページ番号は手で書かない
- key は `page` と `highlight` と `section` の `key=` で付ける。英字で始まる英数字にする。`page-番号` と `cover` は使えない

## 型

| 呼び方 | 使うところ |
|---|---|
| `d.label = "社外秘"` | 右上の表示。最初に決める |
| `d.chapters = [...]` | 章扉の上に並ぶ章の名前 |
| `d.cover(kicker, title, lead, points, byline)` | 表紙 |
| `d.section(no, title, lead, cards, badge)` | 章扉 |
| `d.page(eyebrow, title, note, key)` | 中面 |
| `d.highlight(badge, title, key)` | 判断のお願い |

- `note` の先頭の「※」は自動で付く
- `cover` の `points` は、論点の一覧（`["構成", "進め方"]`）か 1 つの文。右の帯に並ぶ。無ければ帯は出ない
- `page` と `highlight` の題は 28pt。1 行に入らなければ 24pt まで縮み、それでも入らなければ NG になる。全角で 34 字までにする

## 図の部品

| 呼び方 | 描くもの |
|---|---|
| `frame(x, y, w, h, label)` | AWS などの囲み |
| `node(cx, cy, icon, name, sub, tag=)` | アイコンと名前。`tag` は赤い注意 |
| `arrow((x, y), (x, y), ...)` | 矢印。水平と垂直だけ |
| `num(cx, cy, n)` | 丸い番号。矢印の上に置く |
| `pill(x, y, w, h, text)` | 塗りの小さな札。矢印の上に置ける |
| `box(x, y, w, h, title, body, style)` | 箱 |
| `text(x, y, w, h, text)` | 枠の無い文字 |

- `node` のアイコンは 36 x 36。横の矢印は中心から 20 離して始め、18 離して終える
- 下へ出す矢印は、`node` が返す下端の y から始める。名前の幅は `w=`（既定 110）
- アイコンの短い名前: `pc`・`people`・`person`・`cloud`・`app`・`doc`・`search`・`s3`・`kms`・`firehose`・`sqs`・`sns`・`ecs`。ほかは `--icons` で出る名前を書く
- 矢印をアイコンに通さない。離れた相手へは、折れ線で上か下を回す
- `arrow` は `dash=True` で点線、`color=` で色、`both=True` で両向き

## 並べる部品

| 呼び方 | 描くもの |
|---|---|
| `steps(x, y, w, texts)` | 番号つきの説明。`num` と対にする |
| `table(x, y, widths, header, rows, hl, bad, num=)` | 表。`hl` の列は薄い緑、`bad` は薄い赤、`num` は右にそろえる数字の列 |
| `bars(x, y, w, items)` | 横の棒グラフ。`items` は `(名前, 値, 表示)`。4 つ目に `"on"`（注目）か `"bad"`（問題）を足せる |
| `stats(x, y, w, items)` | 大きな数字と説明。`items` は `(数字, 説明)` |
| `cards(x, y, w, h, items)` | 同じ幅の箱を横に並べる |
| `strip(y, head, items)` | 目的など、1 行の一覧 |
| `flow(x, y, w, h, items)` | 矢印でつないだ箱 |
| `phase(y, h, head, sub, title, lead, items)` | 時期と、その中の流れ |
| `bar(y, text, style)` | ページを締める 1 行 |
| `asks(y, items)` | 判断のお願い。承認／修正／保留の欄つき |
| `heading(x, y, text)` | 小見出し |

- `table` の列の番号は、左端が 0。`size=` で文字を大きくできる
- `bars` の値は 0 以上の数で、表示は `"20.1%"` のような文字。いちばん大きい値が端まで伸びる。名前・棒・表示が `w` の中に収まる。100% を端にするときなどは `top=100` を渡す
- `cards` と `flow` は `h=0` で、文字に合う高さになる。高さを決めると、入らないときは文字が 14pt / 13pt から 13pt / 12pt に縮む
- `asks` の 1 件の高さは文字に合う。`h=` で最低の高さを決められ、4 件までは `h=84` にすると読みやすい
- `asks` は、件数が多いと文字が縮む。`highlight` では 6 件、y = 100 から置く中面では 7 件まで
- `asks` は `choices=` で答えの欄を変えられる（案が決まっていない判断なら `"[　　　　]"` など）

`steps`・`node`・`table`・`bars`・`stats`・`cards`・`strip`・`flow`・`phase`・`bar`・`asks`・`heading` は下端の y を返す。次の部品はそこから 14 ほど空けて置く。

選び方:

- 割合や量の比較は `bars`
- 覚えてほしい数字が 1〜3 個なら `stats`
- 項目が 3 列以上なら `table`

## 見た目の決まり

- 枠線は、囲み（`frame`）と点線の箱だけに使う。ふつうの箱は塗りだけで見せる
- 注目させる列か箱は、1 つだけ色を付ける
- `solid` の箱は 1 ページに 1 か所まで。番号と小さな札は数えない
- 箱の中に表を入れない。項目と中身は `text` で並べる
- 文字の少ない箱を大きくしない。`h=0` にするか、`anchor="middle"` で中央に置く

## style の意味

色を飾りに使わない。1 つの資料の中で、同じ意味に同じ style を使う。

| style | 意味 | 見え方 |
|---|---|---|
| `card` | ふつうの箱 | ごく薄い灰緑。`highlight` では白 |
| `soft` | 今回の対象・注目 | 薄い緑 |
| `solid` / `deep` | 見出し・主役 | 緑 / 濃い緑に白い文字 |
| `plain` | 囲み | 白に灰色の細い枠線 |
| `mute` | 脇役・対象外 | ごく薄い灰緑に灰色の文字 |
| `warn` | 今の問題 | 薄い赤に赤い見出し |
| `stop` | 止まる・断る | 白に赤い点線 |
| `later` | これから・未決 | 白に緑の点線 |
| `none` | やらないもの・記入欄 | 白に灰色の点線 |
