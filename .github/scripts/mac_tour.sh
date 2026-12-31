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
for language in en de ru ml ar; do
  "$BINARY" -demoData empty -macDemo YES -demoColourScheme 1 -macSettings YES -macSettingsTab 5 -demoAgents -AppleLanguages "($language)" > "$OUT/agents-$language.txt" 2>&1 &
  app=$!
  sleep 10
  screencapture -x -o "-l$("$OUT/window" "$app")" "$OUT/agents-$language.png"
  kill "$app" 2> /dev/null
done
# The Agents page: as it opens, with a row open, with the menu of levels, and connecting. Whole screen: the menu is a window of its own.
picture() {
  name=$1; shift
  "$BINARY" -demoData empty -macDemo YES -macPage agents -demoAgents "$@" > "$OUT/page-$name.txt" 2>&1 &
  app=$!
  sleep 12
  screencapture -x "$OUT/page-$name.png"
  kill "$app" 2> /dev/null
  grep "DEMO" "$OUT/page-$name.txt"
}
picture closed -demoColourScheme 1
picture open -demoColourScheme 1 -demoOpenChange
picture dark -demoColourScheme 2 -demoOpenChange
picture levels -demoColourScheme 1 -demoLevels
picture sheet -demoColourScheme 1 -demoConnectSheet
picture open-ar -demoColourScheme 1 -demoOpenChange -AppleLanguages "(ar)"
picture levels-de -demoColourScheme 1 -demoLevels -AppleLanguages "(de)"
# Connecting for real, to a settings file made here: the picture shows what macOS asks.
if [ -n "$GITHUB_ACTIONS" ]; then
  echo '{"kept": 1}' > "$HOME/.claude.json"
  "$BINARY" -demoData empty -macDemo YES -macPage agents -demoAgents -demoColourScheme 1 -demoConnectSheet -demoConnect > "$OUT/connect.txt" 2>&1 &
  app=$!
  sleep 9
  screencapture -x "$OUT/page-connecting.png"
  sleep 9
  screencapture -x "$OUT/page-connected.png"
  kill "$app" 2> /dev/null
  grep "DEMO CONNECT" "$OUT/connect.txt"
  echo "DEMO CONNECT file: $(sed 's/dime_[0-9a-f]*/KEY/' "$HOME/.claude.json" | tr '\n' ' ')"
fi
# The question before an agent deletes something.
for language in en de ar; do
  "$BINARY" -demoData empty -macDemo YES -demoColourScheme 1 -macPage agents -demoAgents -demoQuestion -AppleLanguages "($language)" > "$OUT/question-$language.txt" 2>&1 &
  app=$!
  sleep 12
  screencapture -x -o "-l$("$OUT/window" "$app" 480)" "$OUT/question-$language.png"
  kill "$app" 2> /dev/null
done
rm -f "$OUT/window" "$OUT/window.swift"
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
