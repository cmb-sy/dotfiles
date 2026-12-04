import { atom, update } from 'claude-code'
import type { Register } from 'claude-code'

import type { Flow, Step } from '../types'

const EMPTY: Flow = { title: '', steps: [] }
const flow = atom({ plugin: 'progress', key: 'flow' } as const, EMPTY, { shape: 'flow-1' })

const RULE = [
  '# 進み具合のペイン',
  'ユーザーの新しい指示を受けたら、作業に入る前に mcp__progress__flow を呼び、その指示を終えるまでの流れを 2〜6 段で渡す。',
  '各段は state（done / now / next）と text（「対象: やること」の形で 40 字以内。承認が要る段は末尾に「（あなたの承認が要る）」）。',
  '段が終わる・次の段に移る・止まって承認を待つたびに、流れ全体を渡し直す。now は常に 1 つまで。指示が全部終わったら全段を done にして渡す。',
  '質問への回答だけで終わる指示では呼ばない。',
].join('\n')

function clean(input: unknown): Flow | string {
  const v = input as { title?: unknown; steps?: unknown }
  if (!Array.isArray(v?.steps) || v.steps.length === 0 || v.steps.length > 12) return 'steps は 1〜12 件の配列にする'
  const steps: Step[] = []
  for (const s of v.steps as { state?: unknown; text?: unknown }[]) {
    if (s?.state !== 'done' && s?.state !== 'now' && s?.state !== 'next') return 'state は done / now / next のどれか'
    if (typeof s.text !== 'string' || !s.text.trim()) return 'text は空でない文字列にする'
    steps.push({ state: s.state, text: s.text.trim().slice(0, 120) })
  }
  if (steps.filter(s => s.state === 'now').length > 1) return 'now は 1 つまで'
  const title = typeof v.title === 'string' ? v.title.trim().slice(0, 40) : ''
  return { title, steps }
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.tool.register({
      name: 'flow',
      description: 'herdr の右のペイン（⌘⌃→ で開く。時刻と状態の下）に、最新の指示に対する作業の流れ（済・今・次）を出す。\n' + RULE,
      isDeferred: false,
      inputSchema: {
        type: 'object',
        properties: {
          title: { type: 'string', description: '指示の短い名前（任意）' },
          steps: {
            type: 'array',
            items: {
              type: 'object',
              properties: { state: { type: 'string', enum: ['done', 'now', 'next'] }, text: { type: 'string' } },
              required: ['state', 'text'],
            },
          },
        },
        required: ['steps'],
      },
    })
    return next(e)
  })

  on('tool.run', { tool: 'mcp__progress__flow' }, async ($, e) => {
    const got = clean(e as unknown)
    if (typeof got === 'string') return { deny: got }
    await update($, flow, () => got)
    // bin/herdr-progress (the pane right of the chat) reads this file by the
    // session id herdr reports for the Claude pane.
    const id = await $.session.id()
    if (/^[A-Za-z0-9-]+$/.test(id)) {
      await $.process.run(['sh', '-c', 'd="$HOME/.cache/herdr-progress/flow"; mkdir -p "$d" && printf %s "$2" > "$d/$1.json.tmp" && mv "$d/$1.json.tmp" "$d/$1.json"', 'sh', id, JSON.stringify(got)])
    }
    return { result: 'ペインを更新した' }
  })
}
