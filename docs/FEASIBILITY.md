# SignCode: first research report

> Written before the first version, and kept for the record. Some of it is out of date, including the parts on Codex. See [ARCHITECTURE.md](ARCHITECTURE.md) for how it works now.

Research date: 2026-12-17. Sources were read directly, not taken from memory. The sources were Sign-Speak's docs and OpenAPI/AsyncAPI specs, the Codex source at `openai/codex@5bad5ff` (2026-12-17), the Claude Code docs, and the Claude Code mod type declarations (`anthropics/claude-code/mods/types/claude-code.d.ts`). Anything not verified is marked **UNVERIFIED**.

## 1. Sign-Speak (the recognition provider)

### Which API to target
Sign-Speak has two APIs:

| | Legacy (unversioned) | **/v1 (target)** |
|---|---|---|
| Docs | app.theneo.io/sign-speak (now a "go to docs.sign-speak.com" stub) | https://docs.sign-speak.com, `openapi.json`, `asyncapi.json` (3.0.0, `1.0.0-draft`) |
| Base | `https://api.sign-speak.com/recognize-sign`, `wss://…/webrtc-socket` | `https://api.sign-speak.com/v1` |
| Auth | `X-api-key` | `Authorization: Bearer s8k_sk_…` (`X-API-Key` is also accepted) |

The docs say verbatim that "Keys from the older, unversioned Sign-Speak API don't work under `/v1`." **SignCode targets /v1 only.** The key must be a `s8k_sk_` secret key from https://client.sign-speak.com/portal/dashboard.

### Capabilities (verified from the specs)
| Capability | Finding |
|---|---|
| Models | `iris.5.glimpse`, `iris.5.glance` (realtime default), `iris.5.view`, `iris.5.gaze`, plus `slr.4.md` (legacy family). `GET /v1/models` lists what the account can use. |
| Continuous recognition | Realtime only. Needs `session.slr.continuous: true`, the header `Sign-Speak-Beta: slr-continuous`, and an Iris final model of `glance` or higher. It is a **preview**. No approval step is documented, and there is no extra charge. |
| Interim vs final | `slr.transcript.delta` carries the full `text` so far plus `segments[]`, each with `status`: `tentative` → `finalizing` → `final`. A `final` segment keeps its `id` and never changes. `slr.transcript.done` closes the item. |
| Sign activity detection | `slr.sign_activity_detection: {enabled, autotrigger}`, header `sign-activity-detection`. It is a preview and billed per connected minute. |
| Streaming transport | **WebRTC only** (WHIP-style). `POST /v1/realtime/client_secrets` (secret key) → `s8k_cs_…` (valid for 10–600 s, default 60) → `POST /v1/realtime/calls` (body `application/sdp`, 201 + `Location`) → trickle ICE with `PATCH` → `DELETE` to hang up. Events travel as JSON on the data channel `sign-speak-events`. The offer must contain an **audio m-section before the video**. |
| Session lifecycle | `session.created` → `session.waiting{queue_position}` → `session.admitted` (takes "a few seconds even when nothing is waiting") → `slr.start`/`slr.stop` → `session.ended{reason}`. A fatal `error` event comes before any end other than `hung_up`. |
| Frame rate | `slr.fps`: 15 (default) or 30. |
| Vocabulary/context | **REST only**: `POST /v1/sign/translations` takes `hint` ("Context such as names or topic"). The realtime SLR config has **no** hint field (only `asr.hint` exists). |
| REST fallback | `POST /v1/sign/translations {model, input:{data,mime_type}|{file_id}|{url}, hint}` → 202 `queued` → poll `GET /v1/sign/translations/{id}` (or use a webhook). Inline data can be up to 100 MB. |
| Limits | 600 req/min per account. Rolling 30-day input-seconds quota. **2 live realtime sessions per account** by default, 20 waiting, and a 10-minute wait timeout. No session length limit. |
| Pricing | Billed in input seconds. **No public per-second price.** The release notes say Iris is "no extra cost" for Dec 2026. |
| SDKs | A React/React Native SDK is mentioned. No npm/PyPI package name is published. **SignCode uses the HTTP/WebRTC APIs directly.** |

### Privacy and terms (to disclose to users)
- The privacy policy keeps personal information "in perpetuity … while we have a business need". Uploaded content may be used to train Sign-Speak's own models (EULA §7.1 grants a perpetual licence). **No training opt-out is documented.** A deleted file's bytes are purged within 14 days.
- Secret keys are meant for servers ("Never put them in a browser or mobile app"). SignCode keeps the secret key in the macOS Keychain inside a native process and passes only the short-lived `s8k_cs_` client secret to the WebRTC layer.
- EULA §5.1 restricts the *Service* to "personal, non-commercial purposes". It is unclear whether that covers the /v1 API. SignCode is a BYO-key client and does not redistribute Sign-Speak. **Commercial distribution needs written confirmation from Sign-Speak**, which is an open blocker for distribution and not for development.

## 2. OpenAI Codex CLI (source traced at `codex-rs/tui`)

- **Codex has no dictation-into-composer pipeline.** `/voice` (`SlashCommand::Voice`, `chatwidget/realtime.rs`, the `voice-host` and `realtime-webrtc` crates) is a *realtime spoken conversation* with the model over app-server-signalled WebRTC. Its transcripts become conversation items, not composer drafts. So there is no transcription boundary to swap a provider into. **Tier 1 does not exist in Codex.**
- **Fork-free integration point: the external editor.** `app/input.rs::launch_external_editor` (Ctrl+G, `tui.keymap.global.open_external_editor`) works as follows:
  1. It seeds a temp file with `composer_text_with_pending()`.
  2. It runs `$VISUAL`/`$EDITOR` with the terminal handed over (`TerminalHandoff::KeepScreen`).
  3. It calls `apply_external_edit(text.trim_end())`, which **replaces the composer contents and does not submit**.

  This is a documented, stable user-facing contract. A `signcode-edit` program set as `VISUAL` can show live captions, append the confirmed translation to the seed, and return. Typed text is preserved because it arrives as the seed.
- **Tier 2 upstream path (later):** add `SlashCommand::Sign`, which runs the same engine and inserts at the cursor through the composer's existing insert path. The patch would be small and isolated, and its PR could reuse the engine's JSON-lines protocol.
- **Codex Desktop** is not installed here and its source is not public. It is deferred to the Tier 3 accessibility bridge.

## 3. Claude Code

| Mechanism | Can it put text in the composer without submitting? |
|---|---|
| Native voice (`/voice`, `voice:pushToTalk`) | The transcription backend is **not configurable** (audio goes to Anthropic). No provider slot exists, so Tier 1 is not available. |
| Hooks (`UserPromptSubmit`) | No. They can only block a prompt or add context *after* submit. |
| MCP servers, skills, slash commands | No. They act after a turn starts. |
| Keybindings | They map only to built-in actions or `command:<name>`. |
| **Mods** (`$.prompt.fill`) | **Yes, and documented.** "Puts `input.text` in the prompt box as the draft, by `mode`: `replace`, `append`, `insert` at the cursor." `$.prompt.read()` returns `{text, cursor}`. A mod can also add a `/sign` command (bindable with `command:sign`), draw an `AbovePrompt` band (recording indicator, interim text, Stop button), and host the engine with `$.process.open/read/send/close`. |
| External editor (Ctrl+G) | It exists (`chat:externalEditor`). Return semantics are **UNVERIFIED** in the docs, so it is used as a fallback only. |

**Claude Code integration = a SignCode mod.** This is Tier 2, the most native option available. It uses documented APIs and no fork, and the native composer, submission, permissions and account are untouched.

## 4. Prior art (all exist, all MIT except Codex Apache-2.0)
| Repo | Takeaway |
|---|---|
| opensignbridge | A Swift menu-bar app with on-device isolated-gloss recognition (~45 signs). It injects text by AX/clipboard paste and can auto-send. Its AX injection is a useful **Tier 3 reference only**. Its recognition model and auto-submit design are not adopted. |
| claude-voice-input | Injects with `osascript … keystroke`, which is fragile, needs Accessibility permission and can lose focus. Rejected now that `$.prompt.fill` exists. |
| claude-ptt | Global-hotkey daemon plus keystroke injection. Not needed, because ASL can't be push-to-talk and the mod gives a `/sign` toggle. |
| voicemode | MCP conversation tool. It submits through the agent and is not a composer input. Not applicable. |

No code is copied. These repos inform patterns only.

## 5. Decision

```
             ┌───────────── SignCode Engine (Swift, macOS, no 3rd-party deps) ─────────────┐
 Keychain ──►│ SignSpeakProvider: mint client secret (native) ─► WKWebView WebRTC peer      │
 Camera  ───►│   (getUserMedia, audio transceiver + video track, data channel events)       │
             │ TranscriptAssembler: commits only newly-`final` segments (dedupe by seg id) │
             │ JSON-lines protocol on stdout/stdin: state | interim | commit | error | end │
             └───────────────▲───────────────────────────────────▲──────────────────────────┘
                             │                                   │
            Claude Code mod (/sign, band, $.prompt.fill)   signcode-edit ($VISUAL for Codex Ctrl+G)
```

- **Engine** is a small LSUIElement `.app` (its own camera permission prompt, "SignCode would like to access the camera"). It is launched on demand, shows a compact preview panel while recording that serves as the visible indicator, and exits when the session ends. There is no resident daemon.
- **Why WKWebView for WebRTC:** the system WebKit stack provides WebRTC, so no Electron and no vendored libwebrtc are needed. The secret key never enters the web content.
- **REST fallback:** record a clip with AVFoundation, then `POST /v1/sign/translations` with `hint` built from the personal technical dictionary. This mode is also the only one where vocabulary hints reach the recognizer.
- **Never auto-submit.** Sign activity detection and pauses only commit text into the draft.

## 6. Blockers and risks
1. **The Sign-Speak /v1 secret key is required** before live testing. It will be stored in the Keychain.
2. Continuous mode and sign activity detection are previews and may change.
3. Only 2 concurrent realtime sessions per account, and admission takes a few seconds, so cold-start latency is bounded by the provider.
4. The EULA's non-commercial clause needs Sign-Speak's confirmation before public distribution.
5. WKWebView `getUserMedia` inside an LSUIElement app must be validated on macOS 26.6 (planned as the first engine spike).
