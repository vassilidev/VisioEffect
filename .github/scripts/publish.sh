#!/bin/bash
# Once Apple has notarized the .dmg of folder $1 (next to app.zip, the app it holds, and tag):
# staples the .dmg and the app, then publishes the release, or the draft that waited for Apple.
set -e
cd "$1"
TAG=$(cat tag)
xcrun stapler staple VisioEffect.dmg
ditto -x -k app.zip . && xcrun stapler staple VisioEffect.app
spctl -a -t exec VisioEffect.app
ditto -c -k --keepParent VisioEffect.app VisioEffect.zip
if gh release view "$TAG" >/dev/null 2>&1; then
  gh release upload "$TAG" VisioEffect.dmg VisioEffect.zip --clobber
  gh release edit "$TAG" --draft=false --latest
else
  gh release create "$TAG" VisioEffect.dmg VisioEffect.zip --title "VisioEffect ${TAG#v}" --generate-notes
fi
