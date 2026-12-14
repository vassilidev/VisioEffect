#!/bin/bash
# Builds VisioEffect, installs it in /Applications and opens it.
# `./install.sh test` runs the tests instead.
# `./install.sh dmg` builds the release: signed with Developer ID, notarized by Apple, in build/release/
# (VisioEffect.dmg for people, VisioEffect.zip for the app's auto-update). With ASC_KEY_PATH, ASC_KEY_ID and
# ASC_ISSUER_ID (an App Store Connect API key, as in CI) it needs no Apple account in Xcode.
set -e
cd "$(dirname "$0")"

if [ -t 1 ]; then
  B=$'\e[1m' D=$'\e[2m' P=$'\e[38;5;205m' Y=$'\e[38;5;220m' G=$'\e[38;5;42m' R=$'\e[38;5;203m' I=$'\e[38;5;63m' N=$'\e[0m'
fi
LOG=build/install.log
QUIET=$([ "$1" = test ] && echo 1 || true)

step() { [ -n "$QUIET" ] || printf "  ${I}${B}%s${N}  %-34s" "$1" "$2"; }
ok() { [ -n "$QUIET" ] || printf "${G}${B}✓${N} ${D}%s${N}\n" "$1"; }
fail() {
  printf "${R}${B}✗${N}\n\n  ${R}${B}%s${N}\n" "$1"
  [ -n "$2" ] && printf "  %s\n" "$2"
  printf "\n"
  exit 1
}

# Runs a command with its output in the log, and a little spinner meanwhile.
run() {
  "$@" >>"$LOG" 2>&1 &
  local pid=$! i=0 frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  while kill -0 $pid 2>/dev/null; do
    [ -t 1 ] && printf "${P}%s${N}\b" "${frames[i++ % 10]}"
    sleep 0.1
  done
  wait $pid
}

[ -n "$QUIET" ] || printf "\n  ${P}${B}✦ VisioEffect ✦${N}\n  ${D}La caméra qui te fait disparaître de tes visios.${N}\n\n"

step 1 "Xcode"
XCODE=$(xcodebuild -version 2>/dev/null | head -1) ||
  fail "Il faut Xcode." "Installe-le depuis l’App Store (gratuit), ouvre-le une fois, puis relance ./install.sh"
ok "$XCODE"

# The app is signed by the team of the Apple account added in Xcode.
step 2 "Compte Apple Developer"
TEAM=${VISIO_TEAM:-$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null | sed -n 's/.*teamID = \([A-Z0-9]*\);.*/\1/p' | head -1)}
[ -n "$TEAM" ] ||
  fail "Aucun compte Apple Developer dans Xcode." "Ajoute-le dans Xcode → Réglages → Comptes, puis relance ./install.sh"
ok "équipe $TEAM"

# Bundle identifiers are unique across Apple: one per team, unless local.env sets VISIO_ID.
[ -f local.env ] && . ./local.env
ID=${VISIO_ID:-com.visioeffect.$(echo "$TEAM" | tr 'A-Z' 'a-z')}
# The camera's version only changes with its code: macOS needs a restart to swap a camera that is in use.
VERSION=$(cat CameraExtension/*.swift | cksum | cut -d' ' -f1)
printf 'DEVELOPMENT_TEAM = %s\nVISIO_ID = %s\nCURRENT_PROJECT_VERSION = %s\n' "$TEAM" "$ID" "$VERSION" > Local.xcconfig
BUILD="xcodebuild -project VisioEffect.xcodeproj -scheme VisioEffect -derivedDataPath build -allowProvisioningUpdates"
[ -n "$CI" ] || BUILD="$BUILD -allowProvisioningDeviceRegistration"   # never register a CI machine as one of your Macs

if [ "$1" = test ]; then
  exec $BUILD test
fi

if [ "$1" = dmg ]; then
  OUT=build/release
  NAME=${VISIO_VERSION:-$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)}
  AUTH=()
  [ -n "$ASC_KEY_PATH" ] && AUTH=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  rm -rf "$OUT" && mkdir -p "$OUT"
  : > "$LOG"

  step 3 "Archive $NAME"
  run $BUILD -configuration Release MARKETING_VERSION="$NAME" "${AUTH[@]}" -archivePath "$OUT/VisioEffect.xcarchive" archive ||
    fail "L'archive a échoué." "$(grep -m3 'error:' "$LOG" | sed 's/^.*error: //')"
  ok

  # Without an API key, Xcode's own account uploads the app to Apple's notary service.
  DESTINATION=$([ -n "$ASC_KEY_PATH" ] && echo export || echo upload)
  /usr/libexec/PlistBuddy -c "Add method string developer-id" -c "Add signingStyle string automatic" -c "Add teamID string $TEAM" \
    -c "Add destination string $DESTINATION" "$OUT/export.plist" >/dev/null
  step 4 "Signature Developer ID"
  run xcodebuild -exportArchive -archivePath "$OUT/VisioEffect.xcarchive" -exportPath "$OUT/export" -exportOptionsPlist "$OUT/export.plist" \
    -allowProvisioningUpdates "${AUTH[@]}" ||
    fail "La signature Developer ID a échoué." "$(grep -m3 'error:' "$LOG" | sed 's/^.*error: //')"
  ok

  step 5 "Notarisation par Apple"
  if [ -n "$ASC_KEY_PATH" ]; then
    ditto -c -k --keepParent "$OUT/export/VisioEffect.app" "$OUT/notarize.zip"
    run xcrun notarytool submit "$OUT/notarize.zip" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait &&
      run xcrun stapler staple "$OUT/export/VisioEffect.app" ||
      fail "Apple a refusé l'app." "Le détail est dans $LOG (xcrun notarytool log <id> pour la raison)."
    APP="$OUT/export/VisioEffect.app"
  else
    for _ in $(seq 120); do   # usually a few minutes
      xcodebuild -exportNotarizedApp -archivePath "$OUT/VisioEffect.xcarchive" -exportPath "$OUT/notarized" >>"$LOG" 2>&1 && break
      sleep 15
    done
    [ -d "$OUT/notarized/VisioEffect.app" ] || fail "La notarisation n'a pas abouti." "Le détail est dans $LOG"
    APP="$OUT/notarized/VisioEffect.app"
  fi
  xcrun stapler validate "$APP" >>"$LOG" 2>&1 && spctl -a -t exec "$APP" >>"$LOG" 2>&1 ||
    fail "L'app notarisée ne passe pas Gatekeeper." "Le détail est dans $LOG"
  ok

  step 6 "DMG et archive de mise à jour"
  ditto -c -k --keepParent "$APP" "$OUT/VisioEffect.zip"
  mkdir "$OUT/dmg" && ditto "$APP" "$OUT/dmg/VisioEffect.app" && ln -s /Applications "$OUT/dmg/Applications"
  run hdiutil create -volname VisioEffect -srcfolder "$OUT/dmg" -fs HFS+ -format UDZO -ov "$OUT/VisioEffect.dmg" ||
    fail "Impossible de créer le DMG."
  rm -rf "$OUT/dmg" "$OUT/notarize.zip"
  ok "$OUT/VisioEffect.dmg"
  exit 0
fi

mkdir -p build
: > "$LOG"
step 3 "Construction de l'app"
START=$SECONDS
run $BUILD -configuration Release -quiet build ||
  fail "La construction a échoué." "$(grep -m3 'error:' "$LOG" | sed 's/^.*error: //')
  Le détail complet est dans $LOG"
ok "en $((SECONDS - START)) s"

step 4 "Installation dans Applications"
osascript -e 'quit app "VisioEffect"' >/dev/null 2>&1 || true
sleep 1
rm -rf /Applications/VisioEffect.app
ditto build/Build/Products/Release/VisioEffect.app /Applications/VisioEffect.app || fail "Impossible de copier l’app dans Applications."
ok "/Applications/VisioEffect.app"

step 5 "Ouverture"
open /Applications/VisioEffect.app
ok ""

printf "\n  ${Y}${B}Pouf ! C'est prêt.${N} Suis les « Premiers pas » dans la fenêtre VisioEffect.\n\n"
