#!/bin/bash
# Switch the Touch Bar profile: aiusage-switch.sh <profile id>
# Writes state.json and posts a Darwin notification to the app. Requires no permissions.
set -eu
P="${1:?usage: aiusage-switch.sh <profile-id>}"
case "$P" in *[!a-z0-9_-]*) echo "bad profile id" >&2; exit 2;; esac
DIR="$HOME/Library/Application Support/aiusagetracker"
mkdir -p "$DIR"
TMP="$DIR/.state.$$"
printf '{\n  "activeProfile": "%s",\n  "restoreLastProfileOnStartup": true\n}\n' "$P" > "$TMP"
mv -f "$TMP" "$DIR/state.json"
/usr/bin/notifyutil -p com.aiusagetracker.profile-changed
