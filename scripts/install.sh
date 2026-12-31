#!/bin/sh
# Builds ASL Code from this folder, installs it for the current user, and
# connects it to Claude Code and Codex, whichever are on this Mac. Run it again
# to update. Name one to connect only that:  sh scripts/install.sh --claude
#
# Adds ~/Applications/ASL Code.app, ~/.local/bin/aslcode (and aslcode-edit), and
# ~/Library/Application Support/ASL Code. scripts/uninstall.sh removes them.
set -eu
cd "$(dirname "$0")/.."
APP="$HOME/Applications/ASL Code.app"
BUILT="$(scripts/build-app.sh)"
mkdir -p "$HOME/Applications"
rm -rf "$APP"
cp -R "$BUILT" "$APP"
echo "Installed $APP"
hosts=""
for a in "$@"; do case "$a" in --claude) hosts="$hosts claude" ;; --codex) hosts="$hosts codex" ;; *) echo "unknown option: $a" >&2; exit 64 ;; esac; done
# shellcheck disable=SC2086
"$APP/Contents/MacOS/aslcode" connect $hosts
"$APP/Contents/MacOS/aslcode" auth status >/dev/null || echo "Next: open ASL Code to add your Sign-Speak key and allow the camera."
