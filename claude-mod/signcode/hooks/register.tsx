import { atom, read, update } from 'claude-code'
import type { Register } from 'claude-code'

import type { Status, Transcript } from '../types'

// SignCode for Claude Code: start, sign, Done.
//
//  * The Sign button beside the message box, or /sign, turns the camera on.
//  * Words show above the box while they're signed.
//  * Done turns the camera off and puts the text in the box, once.
//
// The words are Sign-Speak's, unchanged. The mod never sends a message, and
// never changes what's already in the box: signed text goes after it.
//
// The camera and recognition live in `signcode session`, which sends the whole
// transcript on every change; this file only shows the latest one.

const OFF: Status = { phase: 'off', detail: '', note: '', locked: '', tentative: '', held: '' }
const status = atom({ plugin: 'signcode', key: 'status' } as const, OFF, { shape: 'v3-status-1' })
const EMPTY: Transcript = { locked: '', tentative: '', uncertain: [], final: false, unconfirmed: false }

/** Below this, Sign-Speak is often guessing (0.42 came back with nobody signing). */
const LOW_CONFIDENCE = 0.6
/** How much of a long message shows above the box. All of it goes in the box. */
const SHOWN = 400

let child: any = null                 // the running `signcode session`
let opening = false                   // it's being started
let stopAsked = false                 // Done was pressed before it had started
let latest: Transcript = EMPTY
let held: Transcript | null = null    // finished text the box hasn't taken yet

async function set($: any, patch: Partial<Status>) {
  await update($, status, s => ({ ...s, ...patch }))
}

function join(before: string, text: string): string {
  return !before || !text || /\s$/.test(before) ? before + text : `${before} ${text}`
}

/** Underlines the words Sign-Speak kept changing. */
function marks(text: string, uncertain: string[]) {
  const words = new Set(uncertain), out: any[] = []
  for (const m of text.matchAll(/[\p{L}\p{N}][\p{L}\p{N}'’.-]*/gu)) {
    const word = m[0].replace(/[.'’-]+$/, '')
    if (words.has(word.toLowerCase())) out.push({ start: m.index ?? 0, end: (m.index ?? 0) + word.length, color: 'warning', underline: true })
  }
  return out
}

/** Puts the finished text in the message box, after anything already there. */
async function place($: any): Promise<boolean> {
  if (!held) return true
  const { locked: text, uncertain } = held
  let isFilled = false
  try {
    const before = (await $.prompt.read()).text
    const fill = before === ''
      ? { text, mode: 'replace', decorations: marks(text, uncertain) }
      : { text: join(before, text).slice(before.length), mode: 'append' }
    isFilled = (await $.prompt.fill(fill)).isFilled
  } catch (err) { $.ui.log(`signcode: ${err}`, { to: 'debug' }) }
  if (isFilled) held = null
  await set($, { held: isFilled ? '' : text })
  return isFilled
}

async function start($: any) {
  if (child || opening) return
  opening = true; stopAsked = false
  try {
    if (!(await place($))) return     // the last message is still waiting for the box
    latest = EMPTY
    await update($, status, () => ({ ...OFF, phase: 'starting' }))
    const home = (await $.env.get('HOME')) ?? ''
    const bin = (await $.env.get('SIGNCODE_BIN')) ?? `${home}/.local/bin/signcode`
    child = (await $.process.open({ argv: [bin, 'session'] })).token
    void listen($, child)
  } catch {
    await update($, status, () => ({ ...OFF, note: 'SignCode isn’t installed. Run scripts/install.sh from its folder.' }))
  } finally { opening = false }
  if (stopAsked) await tell($, 'stop')
}

async function done($: any) {
  if (opening) stopAsked = true
  else await tell($, 'stop')
}

async function tell($: any, type: 'stop' | 'cancel') {
  if (!child) return
  try { await $.process.send({ token: child, text: `{"type":"${type}","v":2}\n` }) } catch { /* already gone */ }
}

async function listen($: any, mine: any) {
  let rest = ''
  try {
    for (;;) {
      const piece: any = await $.process.read({ token: mine })
      if ('exit' in piece) break
      if (piece.stream !== 'stdout') continue
      const lines = (rest + (piece.text ?? '')).split('\n')
      rest = lines.pop() ?? ''
      for (const line of lines) if (line.trim()) await receive($, line)
    }
  } catch { /* the helper is gone */ }
  if (child === mine) await ended($)
}

async function receive($: any, line: string) {
  let e: any
  try { e = JSON.parse(line) } catch { return }
  switch (e.type) {
    case 'state':
      await set($, { phase: e.state === 'signing' || e.state === 'finishing' ? e.state : 'starting', detail: e.state === 'waiting' ? `Waiting for Sign-Speak${e.detail ? `, ${e.detail}` : ''}…` : e.detail ?? '' })
      break
    case 'transcript':
      latest = { ...EMPTY, ...e }
      await set($, { locked: latest.locked, tentative: latest.tentative })
      break
    case 'error':
      await set($, { note: String(e.message || e.code) })
      break
    case 'metric':
      $.ui.log(`signcode ${e.name} ${e.ms} ms`, { to: 'debug' })
      break
    case 'ended':
      await ended($)
      break
  }
}

/** The camera is off and no more words are coming, for whatever reason. */
async function ended($: any) {
  child = null
  const t = latest, wasSigning = (await read($, status)).phase !== 'starting'
  // If it broke off, words that never settled are kept too, and need a check.
  const text = t.final ? t.locked : join(t.locked, t.tentative)
  const unconfirmed = t.unconfirmed || (!t.final && t.tentative !== '')
  latest = EMPTY
  held = text.trim() ? { ...t, locked: text } : null
  const note = !held ? (wasSigning ? 'No signs were recognized.' : '')
    : unconfirmed ? 'The last words weren’t confirmed. Please check them.'
    : (t.confidence ?? 1) < LOW_CONFIDENCE ? 'Sign-Speak wasn’t sure about this. Please check it.' : ''
  await update($, status, s => ({ ...OFF, note: [s.note, note].filter(Boolean).join(' ') }))
  await place($)
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await update($, status, () => OFF)      // after a reload, nothing is running
    await $.command.register({
      name: 'sign',
      description: 'Sign in ASL. Run it again, or click Done, to put your words in the message box',
      immediate: true,
    })
    return next(e)
  })

  on('command.run', { command: 'sign' }, async ($, e) => {
    const say = (text: string) => ({ text, isTextDisplayOnly: true as const })
    if (child || opening) { await done($); return say('Camera off. Your text will appear in the message box.') }
    await start($)
    return say(child ? 'Camera on. Sign, then click Done.' : 'The camera didn’t start. See the note above the message box.')
  })

  // A note is about the last signed message; it goes once Claude is answering.
  on('turn.start', async ($, e, next) => {
    if (e.agentId === undefined && !child) await set($, { note: '' })
    return next(e)
  })

  on('session.end', async ($, e, next) => { await tell($, 'cancel'); return next(e) })

  // Beside the message box: one button, always there.
  on('ui.render', { component: 'BesidePrompt' }, async ($, e, next) => {
    const s = await read($, status)
    if (e.surface !== 'desktop' && e.surface !== 'terminal') return next(e)
    const { Box, Client } = $.ui.resolve(e)
    const state = s.phase === 'finishing' ? 'busy' : s.phase === 'starting' || s.phase === 'signing' ? 'on' : 'idle'
    if (e.surface === 'terminal') return e.props.maxColumns < 8 ? next(e)
      : <Client key="sign-button" module="./sign-button.tsx" width={8} height={3} props={{ state, place: 'text' }} />
    if (e.props.maxColumns >= 5)
      return <Client key="sign-button" module="./sign-button.tsx" width={5} height={5} props={{ state, place: 'beside' }} />
    // Narrow window: no room beside the box. Float at its top right corner
    // instead (a cell of no width takes no room; 1.3 columns is the app's gap).
    if (e.props.floatRows < 2) return next(e)
    return (
      <Box width={0}>
        <Box position="absolute" anchor="above" right={1.3}>
          <Client key="sign-button" module="./sign-button.tsx" width={10} height={2} props={{ state, place: 'above' }} />
        </Box>
      </Box>
    )
  })
  on('ui.message', async ($, e, next) => {
    const action = (e.data as { action?: unknown } | null)?.action
    if (action === 'start') await start($)
    if (action === 'stop') await done($)
    return next(e)
  })

  // Above it: only while something is going on.
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const s = await read($, status)
    if (e.props.hasSurvey || (s.phase === 'off' && !s.note && !s.held)) return next(e)
    const { Box, Button, Text } = $.ui.resolve(e)
    const cameraOn = s.phase === 'starting' || s.phase === 'signing'
    const line = s.detail || { off: '', starting: 'Getting ready…', signing: 'Sign now. Click Done when you’re finished.', finishing: 'Camera off. Finishing your text…' }[s.phase]
    const settled = s.held || s.locked
    return (
      <Box flexDirection="column">
        <Box flexWrap="wrap" columnGap={1}>
          {cameraOn && <Text color="error" bold>● Camera on</Text>}
          {line !== '' && <Text>{line}</Text>}
          {cameraOn && <Button key="band-done" label="Done" onPress={() => done($)} />}
          {s.held !== '' && <Button key="band-put" label="Put text in message box" onPress={() => place($)} />}
          {s.phase === 'off' && !s.held && <Button key="band-ok" label="OK" onPress={() => set($, { note: '' })} />}
        </Box>
        {settled !== '' && <Text>{settled.length > SHOWN ? `…${settled.slice(-SHOWN)}` : settled}</Text>}
        {s.tentative !== '' && <Text dimColor italic>{s.tentative}</Text>}
        {s.note !== '' && <Text color="warning">{s.note}</Text>}
      </Box>
    )
  })
}
