#!/bin/bash
# Removes VisioEffect, its camera and its settings. macOS may ask to confirm removing the camera.
APP=/Applications/VisioEffect.app
if [ -t 1 ]; then P=$'\e[38;5;205m' B=$'\e[1m' N=$'\e[0m'; fi
ID=$(defaults read "$APP/Contents/Info" CFBundleIdentifier 2>/dev/null)
osascript -e 'quit app "VisioEffect"' >/dev/null 2>&1 || true
sleep 1
# The app asks macOS to remove its camera; give it a minute (macOS may ask for a password).
if [ -x "$APP/Contents/MacOS/VisioEffect" ]; then
  "$APP/Contents/MacOS/VisioEffect" --remove-camera &
  PID=$!
  for _ in $(seq 60); do kill -0 $PID 2>/dev/null || break; sleep 1; done
  kill $PID 2>/dev/null || true
fi
rm -rf "$APP" "$HOME/Library/Application Support/VisioEffect"
if [ -n "$ID" ]; then
  rm -rf "$HOME/Library/Caches/$ID" "$HOME/Library/HTTPStorages/$ID"
  defaults delete "$ID" 2>/dev/null
  tccutil reset All "$ID" >/dev/null 2>&1
fi
printf "\n  ${P}${B}Pouf.${N} VisioEffect a disparu, sa caméra et ses réglages aussi.\n\n"
