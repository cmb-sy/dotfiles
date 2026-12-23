# 部品と座標

`<題>.py` に `def build(d):` を書く。`d` に型を足し、返ったページに部品を置く。`build` はページ番号を決めるために 2 回呼ばれるので、中でファイルを書き換えない。

## 座標

- 単位は pt。ページは 960 x 540、左上が (0, 0)。artifact では 1pt が 2px になる
- 中身は x = 60〜900、y = 100〜470 に置く。`highlight` は y = 120 から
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

`note` の先頭の「※」は自動で付く。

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
| `table(x, y, widths, header, rows, hl, bad)` | 表。`hl` の列は薄い緑、`bad` は赤 |
| `cards(x, y, w, h, items)` | 同じ幅の箱を横に並べる |
| `strip(y, head, items)` | 目的など、1 行の一覧 |
| `flow(x, y, w, h, items)` | 矢印でつないだ箱 |
| `phase(y, h, head, sub, title, lead, items)` | 時期と、その中の流れ |
| `bar(y, text, style)` | ページを締める 1 行 |
| `asks(y, items)` | 判断のお願い。承認／修正／保留の欄つき |
| `heading(x, y, text)` | 小見出し |

- `asks` は `choices=` で答えの欄を変えられる（案が決まっていない判断なら `"[　　　　]"` など）。`h=` で 1 件の高さを広げられる

`steps`・`node`・`table`・`cards`・`strip`・`flow`・`phase`・`bar`・`asks`・`heading` は下端の y を返す。次の部品はそこから 14 ほど空けて置く。

## style の意味

色を飾りに使わない。1 つの資料の中で、同じ意味に同じ style を使う。

| style | 意味 |
|---|---|
| `card` | ふつうの箱 |
| `soft` | 今回の対象・注目 |
| `solid` / `deep` | 見出し・主役 |
| `plain` / `mute` | 脇役・対象外 |
| `warn` | 今の問題 |
| `stop` | 止まる・断る |
| `later` | これから・未決 |
| `none` | やらないもの・記入欄 |
