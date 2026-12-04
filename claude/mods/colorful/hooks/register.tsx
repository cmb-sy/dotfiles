import type { Register } from 'claude-code'

// The report format (~/.claude/CLAUDE.md「報告の書式」): a status heading and its
// one-line conclusion, an optional request line, labelled blocks, and an
// optional 前/後 pair. Those lines are drawn here in muted colours; everything
// else stays the engine's markdown.
const C = {
  green: '#7fa878', yellow: '#c2a96a', blue: '#6f8fbf', red: '#bf6f7f',
  mauve: '#9a86b8', sky: '#6fa3ad', peach: '#c08a66', fg: '#cdd6f4', dim: '#7f849c',
}
const STATUS: Record<string, { color: string; mark: string }> = {
  完了: { color: C.green, mark: '✓' },
  要判断: { color: C.yellow, mark: '?' },
  相手待ち: { color: C.blue, mark: '…' },
  失敗: { color: C.red, mark: '✗' },
  回答: { color: C.mauve, mark: '◆' },
}
const LABEL: Record<string, string> = { やったこと: C.sky, 確かめた: C.green, 残り: C.peach }

type Part =
  | { kind: 'md'; text: string }
  | { kind: 'status'; name: string; conclusion: string }
  | { kind: 'ask'; text: string }
  | { kind: 'label'; name: string }
  | { kind: 'before' | 'after'; text: string }

export function split(text: string): Part[] | null {
  const lines = text.split('\n')
  const parts: Part[] = []
  let md: string[] = []
  let found = false
  const flush = () => {
    if (md.join('').trim()) parts.push({ kind: 'md', text: md.join('\n') })
    md = []
  }
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i] ?? ''
    const st = line.match(/^##\s*【(完了|要判断|相手待ち|失敗|回答)】\s*$/)
    const ask = line.match(/^>\s*依頼:\s*(.*)$/)
    const lb = line.match(/^`?【(やったこと|確かめた|残り)】`?\s*$/)
    const ba = line.match(/^-?\s*(前|後)[:：]\s*(.+)$/)
    if (st) {
      flush()
      found = true
      // The conclusion is the next non-empty plain line, drawn inside the frame.
      let j = i + 1
      while (j < lines.length && !(lines[j] ?? '').trim()) j++
      const next = lines[j] ?? ''
      const plain = next.trim() && !/^(>|`?【|##|-|\||```)/.test(next.trim())
      parts.push({ kind: 'status', name: st[1] ?? '', conclusion: plain ? next.trim() : '' })
      if (plain) i = j
    } else if (ask) {
      flush()
      found = true
      parts.push({ kind: 'ask', text: ask[1] ?? '' })
    } else if (lb) {
      flush()
      found = true
      parts.push({ kind: 'label', name: lb[1] ?? '' })
    } else if (ba) {
      flush()
      found = true
      parts.push({ kind: ba[1] === '前' ? 'before' : 'after', text: ba[2] ?? '' })
    } else {
      md.push(line)
    }
  }
  flush()
  return found ? parts : null
}

export const register: Register = on => {
  on('ui.render', { component: 'AssistantMessage' }, async ($, e, next) => {
    if (e.surface !== 'terminal') return next(e)
    const parts = split(e.props.text)
    if (!parts) return next(e)
    const { Box, Text, Markdown } = $.ui.resolve(e)
    return (
      // A little air on the left, so frames and labels sit off the edge.
      <Box flexDirection="column" paddingLeft={2}>
        {parts.map((p, i) => {
          if (p.kind === 'md') {
            // A block's body sits well in from its heading, so the headings alone
            // run down the left edge and read as headings.
            return parts[i - 1]?.kind === 'label'
              ? <Box paddingLeft={4}><Markdown text={p.text} /></Box>
              : <Markdown text={p.text} />
          }
          if (p.kind === 'status') {
            const s = STATUS[p.name] ?? { color: C.fg, mark: '·' }
            return (
              <Box borderStyle="round" borderColor={s.color} paddingX={1} flexDirection="column">
                <Text bold color={s.color}>{s.mark} {p.name}</Text>
                {p.conclusion ? <Text color={C.fg}>{p.conclusion}</Text> : null}
              </Box>
            )
          }
          if (p.kind === 'ask') {
            return (
              <Box borderStyle="round" borderColor={C.yellow} paddingX={1} flexDirection="column" marginTop={1}>
                <Text bold color={C.yellow}>▶ あなたへ</Text>
                <Text color={C.fg}>{p.text}</Text>
              </Box>
            )
          }
          if (p.kind === 'label') {
            const color = LABEL[p.name] ?? C.fg
            // A blank row above each block's label, so the blocks stand apart.
            return (
              <Box marginTop={1}>
                <Text bold color={color}>{p.name}</Text>
              </Box>
            )
          }
          return (
            <Text>
              <Text bold color={p.kind === 'before' ? C.red : C.green}>{p.kind === 'before' ? '前 ' : '後 '}</Text>
              <Text color={p.kind === 'before' ? C.red : C.green}>{p.text}</Text>
            </Text>
          )
        })}
      </Box>
    )
  })
}
