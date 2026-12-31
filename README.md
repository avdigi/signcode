# SignCode

Sign to Claude Code and ChatGPT Codex in American Sign Language. The English, by [Sign-Speak](https://www.sign-speak.com), goes into the app's own message box. You check it and send it.

## Use
| | Claude Code | ChatGPT Codex app |
|---|---|---|
| **Start** | Click the hands button, or type `/sign` | Type `$sign` and send it |
| **Sign** | Your words show as you go | Your words show in the camera window |
| **Done** | Click Done, or `/sign` again | Click Done, or `$sign` again |

The camera turns off and your text goes into the message box. The words are Sign-Speak's, unchanged. Nothing is sent unless you send it.

- **Claude Code:** text goes after anything already in the box. Underlined words are ones Sign-Speak kept changing. Typing `/sign` replaces a draft, so use the button if you have one.
- **ChatGPT Codex:** text replaces what's in the box. To keep something you've typed, put it after the command: `$sign In auth.ts,`.
- **ChatGPT Codex terminal app:** press Ctrl+G. First add `export VISUAL="$HOME/.local/bin/signcode-edit"` to your shell profile.

## Install (macOS 14+)

Paste this into Claude Code or ChatGPT Codex:

> Install SignCode on my Mac from https://github.com/avdigi/signcode. Follow its INSTALL.md.

A small window then helps you add your Sign-Speak key, allow the camera and connect your apps. Open **SignCode** in your Applications folder to see it again.

To do it yourself:

```bash
git clone https://github.com/avdigi/signcode ~/.signcode-source && sh ~/.signcode-source/scripts/install.sh && ~/.local/bin/signcode setup
```

To update, run `git -C ~/.signcode-source pull`, then the installer again. In ChatGPT Codex, approve SignCode's hook once when it asks (**Review hooks**). Until you do, `$sign` still works, but it uses a model turn.

You can bind a key for Claude Code in `~/.claude/keybindings.json`. Running `/sign` from a key leaves what you've typed in the box:

```json
{ "bindings": [ { "context": "Chat", "bindings": { "ctrl+alt+s": "command:sign" } } ] }
```

Check everything with `signcode doctor`.

## Uninstall

```bash
sh scripts/uninstall.sh                         # app, commands, both plugins, camera permission
sh scripts/uninstall.sh --purge-config --forget-key
```

## Configure

`~/Library/Application Support/SignCode/config.json`:

| Setting | Default | Meaning |
|---|---|---|
| `model` | `iris.5.view` | Sign-Speak model for the final text (`iris.5.glance` is faster and less accurate) |
| `interim_model` | `iris.5.glimpse` | A lighter model for not-yet-locked words |
| `continuous` | `true` | Lock phrases while you sign (Sign-Speak preview feature) |
| `eagerness` | `balanced` | `eager`, `balanced` or `patient` |
| `fps` | `30` | 15 or 30 |
| `show_preview` | `true` | Camera preview in the panel |
| `idle_stop_ms` | `60000` | Camera off after this long without signs |
| `finish_timeout_ms` | `45000` | How long to wait for the final text after Done |
| `debug_events` | `false` | Write recognized text, but no video, to `~/Library/Logs/SignCode/` to diagnose problems |
| `max_video_kbps` | `1500` | Video bitrate ceiling. The stream starts near 1 Mbps rather than WebRTC's usual 250 kbps |


## Privacy

Video is captured only while you're signing. It is streamed to Sign-Speak and never saved by SignCode. Sign-Speak's own policy allows them to use content to improve and train their models. Read [docs/PRIVACY.md](docs/PRIVACY.md) before use.

## Develop

```bash
swift test                                   # engine unit tests, including a recorded live session replay
claude plugin test claude-mod/signcode       # Claude Code mod tests against the real engine test kit
python3 -I tests/integration/codex_flow.py <codex-binary>      # signing in the real ChatGPT Codex, stand-in camera and model
python3 -I tests/integration/connect.py codex <codex-binary>   # connecting and removing, in a throwaway home
python3 -I tests/integration/claude_tui.py "$(command -v claude)" claude-mod/signcode   # the mod in the real terminal app
python3 -I tests/integration/live_session.py ~/.local/bin/signcode 9 stop              # real camera
scripts/build-app.sh                         # build/SignCode.app
```

More documentation:
- [docs/FEASIBILITY.md](docs/FEASIBILITY.md): the research and decisions behind this design
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): how the pieces fit
- [docs/PROTOCOL.md](docs/PROTOCOL.md): the engine's wire protocol
- [docs/STATUS.md](docs/STATUS.md): what has been tested, the measurements, limitations and the roadmap
