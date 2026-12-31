# Installing SignCode

**Not a programmer?** Copy this into Claude Code or ChatGPT Codex on your Mac. It does the rest.

> Install SignCode on my Mac from https://github.com/avdigi/signcode. Follow its INSTALL.md.

You'll need a webcam and a Sign-Speak key. When it finishes, a small window helps you add both.

**Rather do it yourself?** Open Terminal, paste this and press Return. If your Mac offers to install developer tools, click Install, then paste it again.

```bash
git clone https://github.com/avdigi/signcode ~/.signcode-source && sh ~/.signcode-source/scripts/install.sh && ~/.local/bin/signcode setup
```

Then see step 6 below for how to start signing.

---

## For the AI agent doing the install

The person may be Deaf and new to coding. Use short, plain sentences. Don't ask them to run commands; run them yourself. Don't suggest anything that needs sound.

1. **Check the Mac.** `sw_vers -productVersion` must be 14 or later. If not, say so and stop.
2. **Check Apple's free developer tools.** If `xcode-select -p` fails, tell the person a window will ask them to install Apple's tools and that they should click Install. Then run `xcode-select --install` and wait until `xcode-select -p` works. It can take several minutes.
3. **Get the code.** `git clone https://github.com/avdigi/signcode ~/.signcode-source`. If the folder is already there, run `git -C ~/.signcode-source pull --ff-only`.
4. **Install.** `sh ~/.signcode-source/scripts/install.sh`. The first build can take a few minutes, so allow up to 10. It connects Claude Code, ChatGPT Codex or both, whichever are on the Mac. No admin password is needed.
5. **Open the setup window.** `~/.local/bin/signcode setup`
6. **Tell the person what's next,** for the app they use:
   - In the SignCode window: paste their Sign-Speak key, then click Allow camera.
   - **Claude Code:** open a new chat and click the hands button beside the message box, or type `/sign`.
   - **ChatGPT Codex:** quit and reopen the ChatGPT app. When it says hooks need review, choose Review hooks and approve SignCode. In a new chat, type `$sign`.

**Never ask for the Sign-Speak key in chat, and never read, print or type it.** It goes only in the SignCode window. Don't approve ChatGPT Codex's hook or any macOS permission for the person.

If something fails, `~/.local/bin/signcode doctor` says what's missing. To remove everything: `sh ~/.signcode-source/scripts/uninstall.sh`.
