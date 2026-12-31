#!/bin/sh
# Stores your Sign-Speak /v1 secret key (s8k_sk_...) in the macOS login Keychain.
# `security` prompts for the value itself, so it never appears in shell history,
# process listings, or chat. Run again to replace it (-U updates in place).
set -eu
SERVICE="dev.signcode.sign-speak"
ACCOUNT="api-key"
echo "Paste your Sign-Speak secret key when prompted (input is hidden)."
security add-generic-password -U -s "$SERVICE" -a "$ACCOUNT" -l "SignCode: Sign-Speak API key" -w
if security find-generic-password -s "$SERVICE" -a "$ACCOUNT" >/dev/null 2>&1; then
  echo "Stored in Keychain as service '$SERVICE'."
fi
