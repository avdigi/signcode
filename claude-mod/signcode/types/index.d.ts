export type Phase = 'off' | 'starting' | 'signing' | 'finishing'

/** One whole transcript, as `signcode session` sends it (docs/PROTOCOL.md). */
export type Transcript = {
  locked: string
  tentative: string
  uncertain: string[]
  final: boolean
  unconfirmed: boolean
  confidence?: number
}

export type Status = {
  phase: Phase
  /** What's happening, when it isn't obvious from the phase. */
  detail: string
  note: string
  /** The words so far: settled, and still being worked out. */
  locked: string
  tentative: string
  /** Finished text the message box couldn't take yet. */
  held: string
}

declare module 'claude-code' {
  interface PluginState {
    signcode: { status: Shaped<Status> }
  }
}
