# Architecture

```
  Claude Code                         SignCode (one Swift program, two roles)
  ───────────                         ───────────────────────────────────────
  claude-mod/  ── JSON lines ──►  signcode session ── private pipes ──►  SignCode.app
  Sign button, message box            starts the app,                     camera window, Keychain key,
                                      passes lines through                WebRTC to Sign-Speak
```

```
  Codex app                                 SignCode
  ─────────                                 ────────
  $sign ── hook ──► signcode codex-hook  ──► stops the prompt, starts signcode codex-sign ──► camera window
  message box ◄── codex://threads/<chat>?prompt=<words> ─────────────────┘ after Done
```

- **Codex: a hook starts it, a link ends it.** The hook stops `$sign` before the model sees it, so signing starts at once and uses nothing. Codex's own link fills the box of that chat and never sends. Until the person approves the hook, `$sign` reaches the model, which calls the `listen` tool; the words still go only to the box. Links to a *new* chat are documented by OpenAI. The same link to an *existing* chat isn't, so a Codex update could change it.
- **A separate app owns the camera.** It's started through LaunchServices, so macOS gives camera permission to *SignCode* and not to your terminal. One process per session: when signing ends, the app exits.
- **WebRTC comes from WebKit**, so there are no third-party dependencies. The page inside the camera window never sees a key, token or call address; Swift does the signalling.
- **The engine owns every rule about words.** The Claude mod only shows the latest [transcript](PROTOCOL.md).

## Code map
| Path | Role |
|---|---|
| `Sources/SignCodeCore/SessionMachine.swift` | What happens on Done, Cancel, a closed window, a lost connection. Pure logic, fully tested. |
| `Sources/SignCodeCore/TranscriptBuilder.swift` | Turns Sign-Speak's updates into one transcript |
| `Sources/SignCodeCore/SignSpeak.swift` | Sign-Speak's API and events |
| `Sources/SignCodeCore/WireProtocol.swift` | The lines between engine and host |
| `Sources/SignCodeCore/Settings.swift` | Keychain key and config |
| `Sources/signcode/Agent.swift`, `CameraPage.swift` | Camera window and call |
| `Sources/signcode/SessionClient.swift` | `signcode session` |
| `Sources/SignCodeCore/Codex.swift`, `Sources/signcode/CodexSign.swift` | Codex app: the `$sign` hook, one signing session, the link that fills the box |
| `Sources/signcode/MCPServer.swift` | Codex app before the hook is approved: the `listen` tool |
| `Sources/signcode/Edit.swift` | Codex terminal app (Ctrl+G) |
| `Sources/signcode/Setup.swift`, `Connect.swift` | The setup window; adding the plugins to Claude Code and Codex |
| `codex-plugin/`, `claude-mod/` | The two plugins. Both ship inside SignCode.app |
| `claude-mod/signcode/hooks/register.tsx` | Claude Code: `/sign`, the words above the message box, the text in it |
| `claude-mod/signcode/hooks/sign-button.tsx` | The button beside the message box |

## Rules
1. **Sign-Speak's words are never changed.** No correction, no second model.
2. **Only the person sends.** SignCode never submits, and never touches a message being sent.
3. **The box is written once, after Done.** In Claude, signed text goes after whatever is there. In Codex it replaces it.
4. **Recognized words aren't dropped.** On a timeout or lost connection the last words are kept and marked unconfirmed. If a dialog blocks the box, the text waits above it with a button.
5. **The camera only starts when the person starts it.**
6. **The camera goes off first.** Text can finish after it.
