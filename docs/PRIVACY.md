# Privacy and security

## What SignCode does
- **Camera.** On only from when you start signing until Done, closing the camera window, or a minute with no signs. The camera window and the green light on your Mac show the whole time. SignCode never asks for the microphone.
- **Video** goes to Sign-Speak only, encrypted (WebRTC). SignCode doesn't save it.
- **Your Sign-Speak key** is kept only in the macOS login Keychain. It's sent only to `api.sign-speak.com`, and is never logged, shown, or passed where other programs could read it.
- **Your words** go only into your own message box. In ChatGPT Codex they get there through a `codex://` link that is opened directly in the ChatGPT Codex app. If ChatGPT Codex can't be opened, they're left on the clipboard and you're told. Setting `debug_events` writes them to `~/Library/Logs/SignCode`; it's off by default.
- **In ChatGPT Codex, a hook sees each message you send,** because that's how it notices `$sign`. It looks only at whether the message starts with `$sign` or `/sign`. It doesn't save or send any message, and it does nothing until you approve it in ChatGPT Codex.
- SignCode adds its plugin to Claude Code and ChatGPT Codex with their own plugin commands. It doesn't change their permissions, approvals or sandbox.

## What Sign-Speak does (their documents, read 2026-12-17; not legal advice)
- [Privacy policy](https://sign-speak.com/legal/privacy): personal information is kept "in perpetuity" while there is a business need. Content may be used to improve their products, including to train their AI models. **No training opt-out is documented.**
- [EULA](https://sign-speak.com/legal/customer): §7.1 grants them a perpetual licence to your content for training. §5.1 limits the service to personal, non-commercial purposes. Commercial use of SignCode needs Sign-Speak's agreement.
- API files are deleted within 14 days of deletion. Realtime sessions upload no files. No realtime video retention period is stated.
- Billing is per input second of recognized signing.

Contact Sign-Speak (contact-us@sign-speak.com) for a data processing agreement or a no-training arrangement before using SignCode with sensitive work.
