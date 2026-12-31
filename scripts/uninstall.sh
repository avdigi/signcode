#!/bin/sh
# Removes what the installer added. Leaves your settings and key unless you add:
#   --purge-config   also delete ~/Library/Application Support/ASL Code
#   --forget-key     also delete the Sign-Speak key from the Keychain
set -u
APP="$HOME/Applications/ASL Code.app"; BIN="$APP/Contents/MacOS/aslcode"
DATA="$HOME/Library/Application Support/ASL Code"
[ -x "$BIN" ] && "$BIN" disconnect
for a in "$@"; do case "$a" in
  --forget-key) [ -x "$BIN" ] && "$BIN" auth delete ;;
  --purge-config) rm -rf "$DATA" ;;
esac; done
for l in aslcode aslcode-edit; do
  case "$(readlink "$HOME/.local/bin/$l" 2>/dev/null)" in *"ASL Code.app/"*) rm "$HOME/.local/bin/$l" ;; esac
done
rm -rf "$APP"
tccutil reset Camera dev.aslcode.agent >/dev/null 2>&1 || true
echo "ASL Code removed. If you set VISUAL to aslcode-edit for the Codex terminal app, remove that line from your shell profile."
