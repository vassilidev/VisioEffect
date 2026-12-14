#!/bin/bash
# Removes VisioEffect, its camera and its settings. macOS asks to confirm removing the camera.
APP=/Applications/VisioEffect.app
if [ -t 1 ]; then P=$'\e[38;5;205m' B=$'\e[1m' N=$'\e[0m'; fi
ID=$(defaults read "$APP/Contents/Info" CFBundleIdentifier 2>/dev/null)
osascript -e 'quit app "VisioEffect"' >/dev/null 2>&1 || true
sleep 1
osascript -e "tell application \"Finder\" to delete POSIX file \"$APP\"" >/dev/null 2>&1 || rm -rf "$APP"
rm -rf "$HOME/Library/Application Support/VisioEffect"
[ -n "$ID" ] && defaults delete "$ID" 2>/dev/null
printf "\n  ${P}${B}Pouf.${N} VisioEffect a disparu, sa caméra et ses réglages aussi.\n\n"
