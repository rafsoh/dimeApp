#!/bin/bash
# Captures Dime's windows for the Mac App Store set. Run on the build Mac from the repo root after a Debug build
# of PR 401's head. Usage: scripts/mac-appstore/capture.sh /path/to/Dime.app OUTDIR
# Each shot: quit Dime, launch with the demo flags, wait, capture the frontmost Dime window with no shadow
# (transparent corners kept: screencapture -o -l <window id>).
set -euo pipefail
APP="$1"; OUT="$2"; mkdir -p "$OUT"
winid() {  # Dime's largest normal window, or with "popover" its largest window above the normal level
  WANT="${1:-main}" swift -e '
import CoreGraphics
import Foundation
let popover = ProcessInfo.processInfo.environment["WANT"] == "popover"
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
func area(_ w: [String: Any]) -> Double {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return (b["Width"] ?? 0) * (b["Height"] ?? 0)
}
let mine = list.filter {
    ($0[kCGWindowOwnerName as String] as? String) == "Dime" && area($0) > 40_000 &&
    (popover ? ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 : ($0[kCGWindowLayer as String] as? Int ?? 0) == 0)
}
print(mine.max { area($0) < area($1) }?[kCGWindowNumber as String] as? Int ?? 0)'
}
shot() {  # name, extra args...
  local name="$1"; shift
  osascript -e 'quit app "Dime"' >/dev/null 2>&1 || true; sleep 2
  open -n "$APP" --args -demoData empty -macDemo -storeShots -ApplePersistenceIgnoreState YES "$@"
  sleep 8
  screencapture -o -x -l"$(winid)" "$OUT/$name.png"
  echo "captured $name"
}
# With a name as the third argument and WINDOW=popover, only the open Quick Add popover.
if [ "${WINDOW:-}" = popover ]; then screencapture -o -x -l"$(winid popover)" "$OUT/$3.png"; exit; fi
L="-demoColourScheme 1"; D="-demoColourScheme 2"
shot 01-log-light        -macPage log $L
shot 02-insights-light   -macPage insights $L
shot 03-plan-light       -macPage plan $L
shot 05-accounts-light   -macPage accounts $L
shot 06-editor-light     -macPage editor $L
shot 07-log-dark         -macPage log $D
shot 08-insights-dark    -macPage insights $D
shot 09-plan-dark        -macPage plan $D
# The menu bar quick add: open it by clicking Dime's menu bar item, then capture the popover window:
#   screencapture -o -x -l"$(winid popover)" "$OUT/10-quick-add-light.png"
# (launched with -demoColourScheme 1), and once more after relaunching with -demoColourScheme 2 for 11-quick-add-dark.png.
osascript -e 'quit app "Dime"' >/dev/null 2>&1 || true
