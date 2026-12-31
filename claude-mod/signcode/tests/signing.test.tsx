import { expect, test } from 'claude-code/testing'

// The camera helper and the message box are stand-ins; the mod and Claude
// Code's hook engine are real. Transcripts use the wire format in docs/PROTOCOL.md.

const pause = (ms = 25) => new Promise<void>(r => setTimeout(r, ms))
type Box = { text: string; cursor: number }

function setup(on: any, opts: { text?: string; onStop?: any[]; refuse?: () => boolean } = {}) {
  const box: Box = { text: opts.text ?? '', cursor: 0 }
  const lines: string[] = [], commands: string[] = [], fills: any[] = [], sent: string[] = [], sleepers: (() => void)[] = []
  let wake = () => {}, running = false, starts = 0
  const emit = (...events: any[]) => {
    for (const e of events) { lines.push(JSON.stringify({ v: 2, ...e }) + '\n'); if (e.type === 'ended') running = false }
    wake()
  }
  on('env.get', (_: any, e: any) => ({ value: e.name === 'HOME' ? '/h' : undefined }))
  on('process.open', () => { running = true; starts++; return { value: { token: `s${starts}` } } })
  on('process.read', async () => {
    while (!lines.length && running) await new Promise<void>(r => (wake = r))
    return { value: lines.length ? { stream: 'stdout', text: lines.shift()! } : { exit: { code: 0, signal: null } } }
  })
  on('process.send', (_: any, e: any) => {
    const type = JSON.parse(e.text).type
    commands.push(type)
    if (type === 'cancel') emit({ type: 'ended', reason: 'canceled' })
    if (type === 'stop' && opts.onStop) emit(...opts.onStop, { type: 'ended', reason: 'stopped' })
    return { value: undefined }
  })
  on('clock.sleep', async (_: any, e: any) => {
    if (e.ms < 5000) await pause(e.ms / 10); else await new Promise<void>(r => sleepers.push(r))
    return { value: undefined }
  })
  on('prompt.read', () => ({ value: { ...box } }))
  on('prompt.fill', (_: any, e: any) => {
    if (opts.refuse?.()) return { isFilled: false, refusal: 'dialog' }
    fills.push(e)
    box.text = e.mode === 'append' ? box.text + e.text : e.text
    box.cursor = box.text.length
    return { isFilled: true }
  })
  on('prompt.submit', (_: any, e: any) => { sent.push(e.text); return { text: e.text } })
  on('command.register', () => ({ value: { command: 'sign' } }))
  on('session.start', (_: any, e: any) => ({ cwd: e.cwd }))
  on('turn.start', (_: any, e: any) => e)
  on('turn.complete', (_: any, e: any) => ({ text: e.answer ?? '' }))
  on('ui.log', () => ({ value: undefined }))
  return { box, commands, fills, sent, emit, timeUp: () => sleepers.splice(0).forEach(f => f()), get starts() { return starts }, get running() { return running } }
}
const t = (locked: string, tentative = '', more = {}) => ({ type: 'transcript', locked, tentative, uncertain: [], final: false, unconfirmed: false, ...more })
const signing = { type: 'state', state: 'signing' }

const sign = ($: any, args = '') => $.command.run({ command: 'sign', args } as any)
async function begin($: any, args = '') {
  await $.session.start({ cwd: '/', surface: 'desktop', isInteractive: true })
  await sign($, args)
}
const band = ($: any, component = 'AbovePrompt', props: any = { hasSurvey: false }) =>
  $.ui.mount({ plugin: 'signcode', surface: 'desktop', component, props } as any)

async function shows($: any, text: string | RegExp) {
  const ui = await band($)
  const found = await ui.find({ type: 'Text', text })
  await ui.unmount()
  return !!found
}

test('words show above the box while signing, and go in the box once, on Done, exactly as Sign-Speak wrote them', async ($, on) => {
  const f = setup(on, { onStop: [t('Open auth.ts, please — Three. js too.', '', { final: true, confidence: 0.99, uncertain: ['auth.ts'] })] })
  await begin($)
  f.emit(signing, t('Open auth.ts,', 'please'))
  await pause()
  expect(await shows($, 'Open auth.ts,')).toBe(true)
  expect(await shows($, 'please')).toBe(true)
  expect(f.box.text).toBe('')
  const ui = await band($)
  await ui.press({ key: 'band-done' })
  await ui.unmount()
  await pause()
  expect(f.commands).toEqual(['stop'])
  expect(f.fills.length).toBe(1)
  expect(f.box.text).toBe('Open auth.ts, please — Three. js too.')
  expect(f.fills[0].decorations).toEqual([{ start: 5, end: 12, color: 'warning', underline: true }])
  expect(f.sent).toEqual([])                                    // never sent for them
})

test('/sign again is Done, and signing again adds to the box', async ($, on) => {
  const f = setup(on, { onStop: [t('One sentence.', '', { final: true })] })
  await begin($)
  f.emit(signing)
  await sign($)
  await pause()
  expect(f.box.text).toBe('One sentence.')
  await sign($)
  f.emit(signing)
  await sign($)
  await pause()
  expect(f.starts).toBe(2)
  expect(f.box.text).toBe('One sentence. One sentence.')
})

test('what is typed before or during signing stays as it is, with the signed text after it', async ($, on) => {
  const f = setup(on, { text: 'Look at @src/app.ts:', onStop: [t('Fix it.', '', { final: true })] })
  await begin($)
  f.emit(signing, t('', 'Fix'))
  await pause()
  f.box.text = 'URGENT. Look at @src/app.ts:'
  await sign($)
  await pause()
  expect(f.box.text).toBe('URGENT. Look at @src/app.ts: Fix it.')
  expect(f.fills.every((x: any) => x.mode === 'append')).toBe(true)
})

test('a message sent while signing goes as typed, and signing carries on', async ($, on) => {
  const f = setup(on)
  await begin($)
  f.emit(signing, t('Hello', ''))
  await pause()
  await $.prompt.submit({ text: 'Typed.', origin: { kind: 'composer' }, wait: true } as any)
  expect(f.sent).toEqual(['Typed.'])
  expect(f.commands).toEqual([])
  expect(f.running).toBe(true)
})

test('the camera never comes back by itself', async ($, on) => {
  const f = setup(on, { onStop: [t('Run the tests.', '', { final: true })] })
  await begin($, 'live')                                        // the old conversation command just signs
  f.emit(signing)
  await sign($)
  await pause()
  f.box.text = ''
  await $.turn.complete({ answer: 'All pass.', durationMs: 1, isAborted: false, turnId: 'a', reason: 'answer' } as any)
  await pause()
  expect(f.starts).toBe(1)
})

test('if signing breaks off, the words so far are kept and need a check', async ($, on) => {
  const f = setup(on)
  await begin($)
  f.emit(signing, t('Fix the bug', 'in login'), { type: 'error', code: 'agent_exited', message: 'The camera stopped.', fatal: true }, { type: 'ended', reason: 'error' })
  await pause()
  expect(f.box.text).toBe('Fix the bug in login')
  expect(await shows($, /camera stopped.*weren’t confirmed/)).toBe(true)
})

test('text a dialog blocked is kept, and signing again does not lose it', async ($, on) => {
  let blocked = true
  const f = setup(on, { refuse: () => blocked, onStop: [t('Yes, go ahead.', '', { final: true })] })
  await begin($)
  f.emit(signing)
  await sign($)
  await pause()
  expect(f.box.text).toBe('')
  await sign($)
  expect(f.starts).toBe(1)
  expect(await shows($, 'Yes, go ahead.')).toBe(true)
  blocked = false
  const ui = await band($)
  await ui.press({ key: 'band-put' })
  await ui.unmount()
  expect(f.box.text).toBe('Yes, go ahead.')
  expect(await shows($, 'Yes, go ahead.')).toBe(false)
})

for (const [what, final, note] of [
  ['a shaky result', t('I don’t know.', '', { final: true, confidence: 0.42 }), /wasn’t sure/],
  ['nothing recognized', t('', '', { final: true }), /No signs were recognized/],
] as const) test(`${what} is pointed out`, async ($, on) => {
  const f = setup(on, { onStop: [final] })
  await begin($)
  f.emit(signing)
  await pause()
  await sign($)
  await pause()
  expect(await shows($, note)).toBe(true)
})

for (const [surface, maxColumns] of [['desktop', 20], ['desktop', 0], ['terminal', 20]] as const) {
  test(`the button at the message box starts and finishes signing (${surface}, ${maxColumns ? 'wide' : 'narrow'})`, async ($, on) => {
    const f = setup(on, { text: 'Half a thought', onStop: [t('continued.', '', { final: true })] })
    await $.session.start({ cwd: '/', surface, isInteractive: true })
    const click = async (label: string) => {
      const ui = await $.ui.mount({ plugin: 'signcode', surface, component: 'BesidePrompt',
        props: { maxColumns, floatRows: 5, floatColumns: 60, isWorking: false, view: { kind: 'main' } } } as any)
      await ui.pointer({ type: 'enter', x: 2, y: 1 } as any)          // the label shows on hover
      expect(await ui.find({ type: 'Text', text: label, in: 'sign-button' } as any)).toBeTruthy()
      await ui.pointer({ type: 'down', x: 2, y: 1, button: 'left' } as any)
      await ui.pointer({ type: 'up', x: 2, y: 1, button: 'left' } as any)
      await ui.unmount()
    }
    await click('Sign')
    f.emit(signing)
    await pause()
    expect(f.starts).toBe(1)
    expect(f.box.text).toBe('Half a thought')
    await click('Done')
    await pause()
    expect(f.commands).toEqual(['stop'])
    expect(f.box.text).toBe('Half a thought continued.')
  })
}
