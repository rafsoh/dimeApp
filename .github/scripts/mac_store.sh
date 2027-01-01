#!/bin/bash
# Takes the Mac App Store pictures of the app that ios.yml just built, on a Retina display made for it, and saves them to
# the ci-screenshots branch under run-<run id>-store. scripts/mac-appstore/build_set.py puts them on their background.
set -uo pipefail
APP=$(find build/Build/Products -maxdepth 2 -name "*.app" -path "*Debug/*" | head -1)
OUT=$(mktemp -d)
TOOLS=$(mktemp -d)
codesign --force --deep --sign - "$APP" || true
clang -fobjc-arc -framework AppKit -o "$TOOLS/retina" scripts/mac-appstore/retina.m || exit 1
"$TOOLS/retina" > "$TOOLS/retina.txt" 2>&1 &
retina=$!
trap 'kill "$retina" 2> /dev/null' EXIT
for _ in $(seq 20); do grep -q RETINA "$TOOLS/retina.txt" && break; sleep 1; done
cat "$TOOLS/retina.txt"

# The Dock would make the window shorter.
defaults write com.apple.dock autohide -bool true; killall Dock; sleep 3

scripts/mac-appstore/capture.sh "$APP" "$OUT"
# A real click: one sent through Accessibility doesn't open Quick Add.
cat > "$TOOLS/click.swift" <<'SWIFT'
import CoreGraphics
import Foundation
let point = CGPoint(x: Double(CommandLine.arguments[1])!, y: Double(CommandLine.arguments[2])!)
for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(150_000)
}
SWIFT
swiftc -o "$TOOLS/click" "$TOOLS/click.swift"
# Quick Add, from Dime's menu bar item.
for look in 1 2; do
  name=$([ "$look" = 1 ] && echo 10-quick-add-light || echo 11-quick-add-dark)
  open -n "$APP" --args -demoData empty -macDemo -storeShots -ApplePersistenceIgnoreState YES -demoColourScheme "$look"
  sleep 8
  place=$(osascript -e 'tell application "System Events" to tell process "Dime" to get position of menu bar item 1 of menu bar 2' | tr -d ,)
  echo "Menu bar item at $place"
  set -- $place
  "$TOOLS/click" $(($1 + 12)) $(($2 + 10))
  sleep 2
  WINDOW=popover scripts/mac-appstore/capture.sh "$APP" "$OUT" "$name"
  screencapture -x "$OUT/screen-$look.png"
  osascript -e 'quit app "Dime"' > /dev/null 2>&1; sleep 2
done
for picture in "$OUT"/*.png; do echo "$(basename "$picture") $(sips -g pixelWidth -g pixelHeight "$picture" | awk '/pixel/ {print $2}' | xargs)"; done

work=$(mktemp -d)
remote="https://x-access-token:${GH_TOKEN}@github.com/${REPO}.git"
git clone -q --depth 1 --branch ci-screenshots "$remote" "$work" || exit 1
folder="run-${RUN}-store"
mkdir -p "$work/$folder" && cp "$OUT"/*.png "$work/$folder/"
cd "$work" || exit 1
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git add "$folder" && git commit -qm "Mac store pictures from run $RUN"
for _ in 1 2 3; do git push -q && break; git pull -q --rebase; done
echo "Saved to ci-screenshots/$folder"
