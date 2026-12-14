#!/bin/bash
# Builds VisioEffect, installs it in /Applications and opens it.
# `./install.sh test` runs the tests instead.
# `./install.sh dmg` builds the release with the Apple account of Xcode: signed with Developer ID, notarized,
# in build/release/ (VisioEffect.dmg for people, VisioEffect.zip for the app's auto-update).
# `./install.sh signed-dmg` (CI) signs with the Developer ID of the keychain and Signing/VisioEffect.provisionprofile,
# no Apple account needed, and makes a signed VisioEffect.dmg: the release workflow notarizes it.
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

OUT=build/release
NAME=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)

# The .dmg: the app and a link to Applications, on a background that says what to do.
# DMG/DS_Store is the Finder layout (window, icon positions, background), saved once from Finder: no Finder needed here.
make_dmg() {
  mkdir -p "$OUT/dmg/.background" && ditto "$1" "$OUT/dmg/VisioEffect.app" && ln -s /Applications "$OUT/dmg/Applications"
  cp DMG/background.tiff "$OUT/dmg/.background/" && cp DMG/DS_Store "$OUT/dmg/.DS_Store"
  run hdiutil create -volname VisioEffect -srcfolder "$OUT/dmg" -fs HFS+ -format UDZO -ov "$OUT/VisioEffect.dmg" ||
    fail "Impossible de créer le DMG."
  rm -rf "$OUT/dmg"
}

if [ "$1" = dmg ]; then
  rm -rf "$OUT" && mkdir -p "$OUT"
  : > "$LOG"
  step 3 "Archive $NAME"
  run $BUILD -configuration Release -archivePath "$OUT/VisioEffect.xcarchive" archive ||
    fail "L'archive a échoué." "$(grep -m3 'error:' "$LOG" | sed 's/^.*error: //')"
  ok

  # Xcode's account signs with the Developer ID it keeps in the cloud, and uploads the app to Apple's notary service.
  /usr/libexec/PlistBuddy -c "Add method string developer-id" -c "Add signingStyle string automatic" -c "Add teamID string $TEAM" \
    -c "Add destination string upload" "$OUT/export.plist" >/dev/null
  step 4 "Signature Developer ID"
  run xcodebuild -exportArchive -archivePath "$OUT/VisioEffect.xcarchive" -exportPath "$OUT/export" -exportOptionsPlist "$OUT/export.plist" \
    -allowProvisioningUpdates ||
    fail "La signature Developer ID a échoué." "$(grep -m3 'error:' "$LOG" | sed 's/^.*error: //')"
  ok

  step 5 "Notarisation par Apple"
  for _ in $(seq 120); do   # usually a few minutes
    xcodebuild -exportNotarizedApp -archivePath "$OUT/VisioEffect.xcarchive" -exportPath "$OUT/notarized" >>"$LOG" 2>&1 && break
    sleep 15
  done
  APP="$OUT/notarized/VisioEffect.app"
  [ -d "$APP" ] || fail "La notarisation n'a pas abouti." "Le détail est dans $LOG"
  xcrun stapler validate "$APP" >>"$LOG" 2>&1 && spctl -a -t exec "$APP" >>"$LOG" 2>&1 ||
    fail "L'app notarisée ne passe pas Gatekeeper." "Le détail est dans $LOG"
  ok

  step 6 "DMG et archive de mise à jour"
  ditto -c -k --keepParent "$APP" "$OUT/VisioEffect.zip"
  make_dmg "$APP"
  ok "$OUT/VisioEffect.dmg"
  exit 0
fi

if [ "$1" = signed-dmg ]; then
  IDENTITY=${VISIO_IDENTITY:-Developer ID Application}
  rm -rf "$OUT" && mkdir -p "$OUT"
  : > "$LOG"
  step 3 "Construction $NAME"
  run xcodebuild -project VisioEffect.xcodeproj -scheme VisioEffect -derivedDataPath build -configuration Release CODE_SIGNING_ALLOWED=NO TeamIdentifierPrefix="$TEAM." build ||
    fail "La construction a échoué." "$(grep -m3 'error:' "$LOG" | sed 's/^.*error: //')"
  ok

  # Signed as Xcode signs it: the camera first, then the app with its profile; hardened runtime and secure timestamp for Apple.
  step 4 "Signature $IDENTITY"
  APP=build/Build/Products/Release/VisioEffect.app
  CAMERA="$APP/Contents/Library/SystemExtensions/$ID.camera.systemextension"
  /usr/libexec/PlistBuddy -c "Add com.apple.security.app-sandbox bool true" -c "Add com.apple.security.application-groups array" \
    -c "Add com.apple.security.application-groups:0 string $TEAM.$ID" "$OUT/camera.entitlements" >/dev/null
  /usr/libexec/PlistBuddy -c "Add com.apple.application-identifier string $TEAM.$ID" -c "Add com.apple.developer.team-identifier string $TEAM" \
    -c "Add com.apple.developer.system-extension.install bool true" -c "Add com.apple.security.device.camera bool true" "$OUT/app.entitlements" >/dev/null
  cp Signing/VisioEffect.provisionprofile "$APP/Contents/embedded.provisionprofile"
  run codesign -f -s "$IDENTITY" -o runtime --timestamp --entitlements "$OUT/camera.entitlements" "$CAMERA" &&
    run codesign -f -s "$IDENTITY" -o runtime --timestamp --entitlements "$OUT/app.entitlements" "$APP" &&
    run codesign --verify --deep --strict "$APP" ||
    fail "La signature a échoué." "Le détail est dans $LOG"
  # Without its certificate in the profile, macOS would kill the app at launch, whatever Apple's notarization says.
  codesign -d --extract-certificates="$OUT/cert" "$APP" 2>/dev/null &&
    security cms -D -i Signing/VisioEffect.provisionprofile | tr -d ' \t\n' | grep -q "$(base64 -i "$OUT/cert0")" ||
    fail "Ce certificat n'est pas dans Signing/VisioEffect.provisionprofile." \
      "Refais le profil : ./install.sh dmg, puis copie Contents/embedded.provisionprofile de build/release/notarized/VisioEffect.app"
  ok

  step 5 "DMG signé"
  make_dmg "$APP"
  run codesign -s "$IDENTITY" --timestamp "$OUT/VisioEffect.dmg" || fail "Impossible de signer le DMG."
  ok "$OUT/VisioEffect.dmg, à notariser"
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
