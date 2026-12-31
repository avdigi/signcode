# Status: 30 December 2026 (v0.4.2)

0.4.0 is 0.3.0 with a new name; the project was called ASL Code. 0.3.0 gave Codex the same start, sign, Done as Claude, and added a setup window and a one-step install. Live camera results below are from 0.2.0; the camera and Sign-Speak code hasn't changed.

## Tested
| What | How | Result |
|---|---|---|
| What happens to words on Done, Cancel, timeouts and lost connections | `swift test`, including a replay of a recorded live session (words and IDs replaced) | 21/21 |
| The Claude Code mod, including the button in wide and narrow windows | `claude plugin test`, Claude Code 2.1.355 | 12/12 |
| The mod in the real Claude Code terminal app: sign, Done, Enter; and adding typed words before Enter | `tests/integration/claude_tui.py`, stand-in camera and model; checks what the model receives | 2/2 |
| `$sign` in the real Codex engine (0.180.0-alpha.5.1): hook approved, and not approved | `tests/integration/codex_flow.py`, stand-in camera and model | 3/3. Approved: the model is never called. Not approved: it's called, but never gets the words |
| Text arriving in the Codex app's message box, new and existing chat | By hand in the app (26.1218.102019), test text | Pass. Exact text, not sent, a running task undisturbed |
| Connect, update and remove, Claude Code and Codex | `tests/integration/connect.py`, throwaway home | 2/2 |
| Building with only Apple's command line tools | `scripts/build-app.sh` | Pass |
| Camera and Sign-Speak, live (22 December): Done, canceling, window closed | `tests/integration/live_session.py` | Pass. Camera off 0.3 s after Done, final text 2.6 s after Done, nothing left running |
| Installed app and mod together, live camera | `claude_tui.py … real-camera` | **Not passed.** The camera came on, but Sign-Speak kept the session at "number 1 in line" (over 40 s), so no signing was tested |

Camera start took 0.9–1.5 s after launch, and up to 6 s while this Mac was very busy.

## Not tested yet
- **Hanging up a call canceled while it was being placed.** Before this fix, such a call was never hung up. Sign-Speak calls have no time limit and an account gets 2 at once by default, so leftover calls probably caused the wait above; Sign-Speak being full would look the same. The fix is built but hasn't been run against Sign-Speak.
- **Signing in the Claude desktop app.** The button shows there, but a whole message hasn't been signed there in this version.
- **Recognition accuracy since 0.2.0.** Video settings and model are the same as before, when one sentence scored 94% with `iris.5.view`.
- **Running `/sign` from a keyboard shortcut.**
- **Signing a whole message in the Codex app.** Its parts are tested above, but not together with a real camera, and not the app's own "Review hooks" screen.
- **Installing on someone else's Mac,** including saving a new key and allowing the camera from the setup window.

## Limits
- Sign-Speak gives one confidence for a whole message, none per word. Underlined words are SignCode's own estimate.
- Continuous recognition is a Sign-Speak preview and may change.
- Each person builds the app on their own Mac. A ready-made download needs an Apple Developer ID and notarization, or macOS blocks it.
- Codex: text replaces what's in the message box. The link to an existing chat isn't documented by OpenAI and could change.
- Sign-Speak's EULA (§5.1 "personal, non-commercial", and training on content) needs their written terms before any public or commercial release.
