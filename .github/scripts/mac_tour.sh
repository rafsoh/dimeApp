#!/bin/bash
# Walks through the Mac app that ios.yml just built, in its demo store (see ClickProbe.swift), and saves pictures and
# recordings to the ci-screenshots branch under run-<run id>-mac.
set -uo pipefail
APP=$(find build/Build/Products -maxdepth 2 -name "*.app" -path "*Debug/*" | head -1)
BINARY="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$APP/Contents/Info.plist")"
OUT=$(mktemp -d)
echo "App: $BINARY"
codesign --force --deep --sign - "$APP" || true
clang -fobjc-arc -framework AppKit -framework CoreGraphics .github/scripts/retina_display.m -o "$OUT/../retina" && { "$OUT/../retina" & retina=$!; }
sleep 6
for look in 1 2; do
  name=$([ "$look" = 2 ] && echo dark || echo light)
  mkdir -p "$OUT/$name"
  "$BINARY" -demoData empty -macDemo YES -macTeaser YES -demoColourScheme "$look" -macTour "$OUT/$name" > "$OUT/$name/log.txt" 2>&1 &
  app=$!
  for _ in $(seq 70); do kill -0 "$app" 2> /dev/null || break; sleep 1; done
  kill "$app" 2> /dev/null
  grep -E "TOUR|Fatal|error" "$OUT/$name/log.txt"
done
kill "${retina:-0}" 2> /dev/null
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
