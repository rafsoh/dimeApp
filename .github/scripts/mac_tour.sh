#!/bin/bash
# Walks through the Mac app that ios.yml just built, in its demo store (see ClickProbe.swift), and saves pictures and
# recordings to the ci-screenshots branch under run-<run id>-mac.
set -uo pipefail
APP=$(find build/Build/Products -maxdepth 2 -name "*.app" -path "*Debug/*" | head -1)
BINARY="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$APP/Contents/Info.plist")"
OUT=$(mktemp -d)
echo "App: $BINARY"
codesign --force --deep --sign - "$APP" || true
for look in 2 1; do
  name=$([ "$look" = 2 ] && echo dark || echo light)
  mkdir -p "$OUT/$name"
  date +%s.%N > "$OUT/$name/recording-start.txt"
  screencapture -v -V 110 -x "$OUT/$name/tour.mov" &
  recorder=$!
  "$BINARY" -demoData empty -macDemo YES -demoColourScheme "$look" -macWindowSize 1280x800 -macSettings YES -macTour "$OUT/$name" \
    > "$OUT/$name/log.txt" 2>&1 &
  app=$!
  for _ in $(seq 360); do kill -0 "$app" 2> /dev/null || break; sleep 1; done
  kill "$app" 2> /dev/null
  # The recording ends by itself after 110 seconds, but it sometimes never does, and a run then waited until its limit.
  for _ in $(seq 120); do kill -0 "$recorder" 2> /dev/null || break; sleep 1; done
  if kill -0 "$recorder" 2> /dev/null; then echo "The recording didn't end by itself"; kill -9 "$recorder" 2> /dev/null; fi
  wait "$recorder" 2> /dev/null
  grep -E "TOUR|CLICKED|DEAD|MISSING|Fatal|error" "$OUT/$name/log.txt"
done
# The Log with bills still to come: Upcoming closed and open, wide and narrow.
for look in 1 2; do
  folder="$OUT/upcoming-$([ "$look" = 2 ] && echo dark || echo light)"
  mkdir -p "$folder"
  "$BINARY" -demoData empty -macDemo YES -demoColourScheme "$look" -macWindowSize 1280x800 -demoUpcoming YES -macTour "$folder" > "$folder/log.txt" 2>&1 &
  app=$!
  for _ in $(seq 60); do kill -0 "$app" 2> /dev/null || break; sleep 1; done
  kill "$app" 2> /dev/null
done
"$BINARY" -demoData empty -macDemo YES -macClickProbe YES > "$OUT/probe.txt" 2>&1 &
app=$!
for _ in $(seq 380); do kill -0 "$app" 2> /dev/null || break; sleep 1; done
kill "$app" 2> /dev/null
grep -E "PROBE|DEAD|MISSING|CLIPPED|FRAMES" "$OUT/probe.txt"
# Settings, which opens behind the main window, in the languages with the longest tab names and one read right to left.
cat > "$OUT/window.swift" <<'SWIFT'
import CoreGraphics
let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
for window in windows where window[kCGWindowOwnerPID as String] as? Int32 == Int32(CommandLine.arguments[1]) {
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    if bounds["Width"] == Double(CommandLine.arguments.dropFirst(2).first ?? "700"), let number = window[kCGWindowNumber as String] as? Int { print(number); break }
}
SWIFT
swiftc -o "$OUT/window" "$OUT/window.swift"
# Moves the pointer to a point, and with "click" or "return" also presses. Only on GitHub's Macs, which no one is using.
cat > "$OUT/pointer.swift" <<'SWIFT'
import CoreGraphics
import Foundation
let arguments = CommandLine.arguments
let point = CGPoint(x: Double(arguments[1])!, y: Double(arguments[2])!)
func post(_ event: CGEvent?) { event?.post(tap: .cghidEventTap); usleep(100_000) }
func mouse(_ type: CGEventType, _ at: CGPoint) { post(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)) }
switch arguments.dropFirst(3).first {
case "return": for down in [true, false] { post(CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down)) }
default:
    mouse(.mouseMoved, CGPoint(x: point.x - 3, y: point.y))
    mouse(.mouseMoved, point)
    if arguments.count > 3 { mouse(.leftMouseDown, point); mouse(.leftMouseUp, point) }
}
SWIFT
swiftc -o "$OUT/pointer" "$OUT/pointer.swift"
for language in en de ru ml ar; do
  "$BINARY" -demoData empty -macDemo YES -demoColourScheme 1 -macSettings YES -macSettingsTab 5 -demoAgents -AppleLanguages "($language)" > "$OUT/agents-$language.txt" 2>&1 &
  app=$!
  sleep 10
  screencapture -x -o "-l$("$OUT/window" "$app")" "$OUT/agents-$language.png"
  kill "$app" 2> /dev/null
done
# Its Activity, with a row open, then on the whole screen the menu of levels, which is a window of its own.
settings() {
  name=$1; shift
  "$BINARY" -demoData empty -macDemo YES -macSettings YES -macSettingsTab 5 "$@" > "$OUT/agents-$name.txt" 2>&1 &
  app=$!
  sleep 10
  case $name in
    levels*) screencapture -x "$OUT/agents-$name.png" ;;
    *) screencapture -x -o "-l$("$OUT/window" "$app")" "$OUT/agents-$name.png" ;;
  esac
  kill "$app" 2> /dev/null
}
settings dark -demoAgents -demoColourScheme 2
settings activity -demoAgents -demoColourScheme 1 -demoActivity
settings activity-open -demoAgents -demoColourScheme 1 -demoActivity -demoOpenChange
settings activity-dark -demoAgents -demoColourScheme 2 -demoActivity -demoOpenChange
settings activity-ar -demoAgents -demoColourScheme 1 -demoActivity -demoOpenChange -AppleLanguages "(ar)"
settings levels -demoAgents -demoColourScheme 1 -demoLevels
settings levels-de -demoAgents -demoColourScheme 1 -demoLevels -AppleLanguages "(de)"
settings none -demoColourScheme 1
# Connecting for real, to a settings file made here: the picture shows what macOS asks.
if [ -n "$GITHUB_ACTIONS" ]; then
  echo '{"kept": 1}' > "$HOME/.claude.json"
  "$BINARY" -demoData empty -macDemo YES -macSettings YES -macSettingsTab 5 -demoAgents -demoColourScheme 1 -demoConnect > "$OUT/connect.txt" 2>&1 &
  app=$!
  sleep 9
  screencapture -x "$OUT/agents-connecting.png"
  changed() { ! grep -q '^{"kept": 1}$' "$HOME/.claude.json"; }
  "$OUT/pointer" 0 0 return; sleep 3
  changed && echo "DEMO CONNECT pressed Return" || { "$OUT/pointer" 892 505 click; sleep 3; changed && echo "DEMO CONNECT clicked"; }
  screencapture -x "$OUT/agents-connected.png"
  kill "$app" 2> /dev/null
  grep "DEMO CONNECT" "$OUT/connect.txt"
  echo "DEMO CONNECT file: $(sed 's/dime_[0-9a-f]*/KEY/' "$HOME/.claude.json" | tr '\n' ' ')"
fi
# Under the pointer: the row that opens Activity, a row in it, and a line in an open one.
if [ -n "$GITHUB_ACTIONS" ]; then
  hover() {
    name=$1 x=$2 y=$3; shift 3
    "$BINARY" -demoData empty -macDemo YES -macSettings YES -macSettingsTab 5 -demoAgents -demoFront "$@" > "$OUT/hover-$name.txt" 2>&1 &
    app=$!
    sleep 9
    "$OUT/pointer" "$x" "$y"
    sleep 1
    screencapture -x "$OUT/hover-$name.png"
    kill "$app" 2> /dev/null
  }
  hover activity 500 298 -demoColourScheme 1
  hover activity-dark 500 298 -demoColourScheme 2
  hover row 460 395 -demoColourScheme 1 -demoActivity
  hover line 460 538 -demoColourScheme 1 -demoActivity -demoOpenChange
fi
# The question before an agent deletes something.
for language in en de ar; do
  "$BINARY" -demoData empty -macDemo YES -demoColourScheme 1 -macSettings YES -macSettingsTab 5 -demoAgents -demoQuestion -AppleLanguages "($language)" > "$OUT/question-$language.txt" 2>&1 &
  app=$!
  sleep 12
  screencapture -x -o "-l$("$OUT/window" "$app" 480)" "$OUT/question-$language.png"
  kill "$app" 2> /dev/null
done
rm -f "$OUT/window" "$OUT/window.swift" "$OUT/pointer" "$OUT/pointer.swift"
ls -lR "$OUT"

work=$(mktemp -d)
remote="https://x-access-token:${GH_TOKEN}@github.com/${REPO}.git"
git clone -q --depth 1 --branch ci-screenshots "$remote" "$work" || exit 1
mkdir -p "$work/run-$RUN-mac"
cp -R "$OUT/." "$work/run-$RUN-mac/"
git -C "$work" add -A
git -C "$work" -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
  commit -q -m "Mac tour for run $RUN at ${GITHUB_SHA:0:7}"
for try in 1 2 3 4; do
  git -C "$work" push -q origin ci-screenshots && exit 0
  sleep $((try * 15))
  git -C "$work" pull -q --rebase origin ci-screenshots || true
done
exit 1
