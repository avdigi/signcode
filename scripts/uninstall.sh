#!/bin/sh
# Removes what the installer added. Leaves your settings and key unless you add:
#   --purge-config   also delete ~/Library/Application Support/SignCode
#   --forget-key     also delete the Sign-Speak key from the Keychain
set -u
APP="$HOME/Applications/SignCode.app"; BIN="$APP/Contents/MacOS/signcode"
DATA="$HOME/Library/Application Support/SignCode"
[ -x "$BIN" ] && "$BIN" disconnect
for a in "$@"; do case "$a" in
  --forget-key) [ -x "$BIN" ] && "$BIN" auth delete ;;
  --purge-config) rm -rf "$DATA" ;;
esac; done
for l in signcode signcode-edit; do
  case "$(readlink "$HOME/.local/bin/$l" 2>/dev/null)" in *"SignCode.app/"*) rm "$HOME/.local/bin/$l" ;; esac
done
rm -rf "$APP"
tccutil reset Camera dev.signcode.agent >/dev/null 2>&1 || true
echo "SignCode removed. If you set VISUAL to signcode-edit for the ChatGPT Codex terminal app, remove that line from your shell profile."
