import { expect, test } from 'claude-code/testing'

const REPORT = [
  '## 【完了】',
  'ラベルが外れないようにした',
  '',
  '> 依頼: 一覧で見て',
  '',
  '`【やったこと】`',
  '- 会話 ID に移す',
  '',
  '前: 名前を変えると落ちる',
  '後: 名前を変えても残る',
].join('\n')

for (const surface of ['terminal'] as const) {
  test(`the report's lines are drawn framed and coloured (${surface})`, async $ => {
    const ui = await $.ui.mount({
      plugin: 'colorful', surface, component: 'AssistantMessage',
      props: { text: REPORT, isFirstOfReply: true },
    })
    expect((await ui.find({ type: 'Text', text: /完了/ }))?.text).toBe('✓ 完了')
    // The conclusion moves into the frame, so it is not drawn twice.
    expect((await ui.find({ type: 'Text', text: /^ラベルが外れない/ }))?.text).toBe('ラベルが外れないようにした')
    expect((await ui.find({ type: 'Text', text: /あなたへ/ }))?.text).toBe('▶ あなたへ')
    expect((await ui.find({ type: 'Text', text: /やったこと/ }))?.text).toBe('やったこと')
    expect((await ui.find({ type: 'Text', text: /^前 / }))?.text).toBe('前 名前を変えると落ちる')
    await ui.unmount()
  })
}

test('a reply without the report format is left to the engine', async $ => {
  const ui = await $.ui.mount({
    plugin: 'colorful', surface: 'terminal', component: 'AssistantMessage',
    props: { text: 'ふつうの返答', isFirstOfReply: true },
  })
  expect(await ui.find({ type: 'Text', text: /あなたへ/ })).toBeUndefined()
  await ui.unmount()
})
