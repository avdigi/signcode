# `signcode session` wire protocol (v2)

One JSON object per line. Unknown fields and unknown `type`s must be ignored.

## Engine → host (stdout)
| `type` | Fields | What the host does |
|---|---|---|
| `state` | `state`: `connecting` \| `waiting` \| `signing` \| `finishing`; optional `detail` | Show it |
| `transcript` | `locked`, `tentative`, `uncertain[]`, `final`, `unconfirmed`, optional `confidence` | Show this in place of the last one |
| `error` | `code`, `message`, `fatal` | Show it. A fatal error is followed by `ended`. |
| `metric` | `name`, `ms` since activation | Optional |
| `ended` | `reason`: `stopped` \| `canceled` \| `error` … | Last event. The camera is already off. |

**`transcript` is always the whole text so far, never a piece.** A host that misses or repeats one still ends up right.

- `locked`: settled words, exactly as Sign-Speak wrote them.
- `tentative`: words still being worked out. They may change.
- `uncertain`: words in `locked` that kept changing before they settled. This is SignCode's own estimate; Sign-Speak gives one confidence for a whole utterance and none per word.
- `final`: nothing more is coming.
- `unconfirmed`: Sign-Speak never settled the last words (it took too long, or the connection dropped). They're kept, and the host should ask for a check.

## Host → engine (stdin)
- `{"type":"stop","v":2}`: camera off now, then finish the text. A final `transcript` and `ended` follow.
- `{"type":"cancel","v":2}`: camera off, end now. Unsettled words are dropped.
- Closing stdin, or SIGINT, SIGTERM or SIGHUP, is the same as `cancel`.

Error codes from SignCode: `no_api_key`, `not_installed`, `launch_failed`, `agent_timeout`, `agent_exited`, `camera_denied`, `no_camera`, `camera_failed`, `camera_lost`, `camera_page_crashed`, `webrtc_failed`, `connection_failed`, `connection_lost`, `network`, `idle`. Sign-Speak's own codes pass through unchanged.
