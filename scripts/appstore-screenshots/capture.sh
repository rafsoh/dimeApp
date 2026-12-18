#!/usr/bin/env bash
# Captures the raw app screens for the App Store screenshots, per App Store locale, against the
# seeded `-demoData varied` store, in the locale's language, region and currency.
#
# Devices:
#   iphone  iPhone 17 Pro Max (iOS 26.4), 1320px wide
#   duo     iPhone Duo (iOS 27.1), 1398px wide
#   ipad    iPad Pro 13-inch (M4) in landscape, 2752×2064
#   watch   Apple Watch Ultra 2 (49mm) or another watchOS simulator whose screen is
#           410×502 or 422×514 (full screen, no bezel)
#
# Usage: scripts/appstore-screenshots/capture.sh [--skip-build] [--only iphone|duo|ipad|watch] [--screens name,name] [locale ...]
# --only takes one device or a comma-separated list. With no --only, every device is captured.
# Writes out/raw/<locale>/{iphone,duo,ipad,watch}/<screen>.png. Defaults to every locale in locales.sh.
#
# Uses dedicated simulators ("Dime Screenshots iPhone", "Dime Screenshots Duo", "Dime Screenshots iPad",
# "Dime Screenshots Watch"), created on first run: demo runs write the chosen currency to the app's settings.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$DIR/../.." && pwd)"
source "$DIR/locales.sh"

BUNDLE_ID="com.rafaelsoh.dime"
WATCH_BUNDLE_ID="com.rafaelsoh.dime.watchkitapp"
DERIVED="$DIR/out/derived"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-27.1.app/Contents/Developer}"

BUILD=1
ONLY=""
SCREENS=""
LOCALES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --skip-build) BUILD=0 ;;
    --only) ONLY="$2"; shift ;;
    --screens) SCREENS=",$2,"; shift ;;
    -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) LOCALES+=("$1") ;;
  esac
  shift
done
[ ${#LOCALES[@]} -gt 0 ] || LOCALES=("${ALL_LOCALES[@]}")

if [ -n "$ONLY" ]; then
  IFS=',' read -ra only_parts <<< "$ONLY"
  for part in "${only_parts[@]}"; do
    case "$part" in
      iphone|duo|ipad|watch) ;;
      *) echo "Unknown --only '$part' (use iphone, duo, ipad, watch)" >&2; exit 1 ;;
    esac
  done
fi

# True when that device should be captured. Empty --only means all of them.
want() {
  [ -z "$ONLY" ] && return 0
  case ",$ONLY," in
    *",$1,"*) return 0 ;;
    *) return 1 ;;
  esac
}

# name|appearance|launch arguments
IPHONE_SCREENS=(
  "log|light|"
  "insights|light|-screenshotTab Insights -insightsTimeFrame 1 -insightsOffset -1"
  "add|light|-screenshotAdd"
  "budgets|light|-screenshotTab Budget"
  "accounts|light|-demoBalances"
  "settings|light|-screenshotTab Settings"
  "dark_log|dark|"
  "categories|light|-screenshotTab Insights -insightsTimeFrame 2 -insightsSheet categories"
)
DUO_SCREENS=(
  "add|light|-screenshotAdd"
  "insights|light|-screenshotTab Insights -insightsTimeFrame 1 -insightsOffset -1"
  "budgets|light|-screenshotTab Budget"
  "accounts|light|-demoBalances"
  "settings|light|-screenshotTab Settings"
  "dark_log|dark|"
  "categories|light|-screenshotTab Insights -insightsTimeFrame 2 -insightsSheet categories"
)
# Same screens as iPhone, framed later as a landscape iPad. The iPad app supports every orientation.
IPAD_SCREENS=(
  "log|light|"
  "add|light|-screenshotAdd"
  "insights|light|-screenshotTab Insights -insightsTimeFrame 1 -insightsOffset -1"
  "budgets|light|-screenshotTab Budget"
  "accounts|light|-demoBalances"
  "settings|light|-screenshotTab Settings"
  "dark_log|dark|"
  "categories|light|-screenshotTab Insights -insightsTimeFrame 2 -insightsSheet categories"
)
# name| -watchPreview screen. The Watch app has no budgets page (those stay on iPhone and iPad).
# The circular New Expense complication sits on a watch face, which simctl cannot configure, so it
# is not part of this capture. App Store Connect wants the full-screen app, not a watch face.
WATCH_SCREENS=(
  "log|home"
  "entry|amount"
  "review|review"
  "accounts|accounts"
)

simulator() {
  local name="$1" type="$2" runtime="$3" udid
  udid="$(xcrun simctl list devices -j | python3 -c "
import json, sys
for devices in json.load(sys.stdin)['devices'].values():
    for d in devices:
        if d['name'] == '$name' and d['isAvailable']:
            print(d['udid']); sys.exit()")"
  [ -n "$udid" ] || udid="$(xcrun simctl create "$name" "com.apple.CoreSimulator.SimDeviceType.$type" "com.apple.CoreSimulator.SimRuntime.$runtime")"
  printf '%s' "$udid"
}

# Reuse a named simulator, or create one from the first device type that exists, on the newest
# runtime for that platform (iOS or watchOS). Device tokens are CoreSimulator type suffixes.
simulator_prefer() {
  local name="$1" platform="$2"
  shift 2
  local wanted result head type runtime udid
  wanted="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "$@")"
  result="$(xcrun simctl list -j | python3 -c '
import json, sys
name, platform, wanted = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
data = json.load(sys.stdin)
for devices in data.get("devices", {}).values():
    for d in devices:
        if d.get("name") == name and d.get("isAvailable", True):
            print(d["udid"])
            sys.exit(0)
types = data.get("devicetypes", [])

def norm(text):
    return "".join(ch for ch in text.lower() if ch.isalnum())

def match(token):
    full = token if token.startswith("com.apple.") else "com.apple.CoreSimulator.SimDeviceType." + token
    for t in types:
        if t.get("identifier") == full:
            return full
    # Identifiers grow suffixes ("iPad-Pro-13-inch-M4-8GB") and display names use spaces
    # ("iPad Pro 13-inch (M4)"). A token matches as a prefix of the identifier or as text
    # inside the name, so the M4 preference still wins when only the RAM variants exist.
    needle = norm(token)
    if not needle:
        return None
    for t in types:
        ident = t.get("identifier", "")
        suffix = norm(ident.rsplit(".", 1)[-1])
        if suffix.startswith(needle) or needle in norm(t.get("name", "")):
            return ident
    return None

chosen = next((found for found in (match(token) for token in wanted) if found), None)
if not chosen:
    sys.stderr.write("No simulator device type among: %s\n" % ", ".join(wanted))
    sys.exit(1)
prefix = "com.apple.CoreSimulator.SimRuntime." + platform
runtimes = [r for r in data.get("runtimes", []) if r.get("isAvailable") and str(r.get("identifier", "")).startswith(prefix)]
if not runtimes:
    sys.stderr.write("No available %s runtime\n" % platform)
    sys.exit(1)

def version_key(runtime):
    parts = []
    for piece in str(runtime.get("version", "0")).split("."):
        parts.append(int(piece) if piece.isdigit() else 0)
    return parts

runtimes.sort(key=version_key)
print("CREATE")
print(chosen)
print(runtimes[-1]["identifier"])
' "$name" "$platform" "$wanted")"
  head="$(printf '%s\n' "$result" | head -1)"
  if [ "$head" = "CREATE" ]; then
    type="$(printf '%s\n' "$result" | sed -n '2p')"
    runtime="$(printf '%s\n' "$result" | sed -n '3p')"
    echo "Creating $name ($type on $runtime)" >&2
    udid="$(xcrun simctl create "$name" "$type" "$runtime")"
  else
    udid="$head"
  fi
  printf '%s' "$udid"
}

width_of() {
  sips -g pixelWidth "$1" 2>/dev/null | awk '/pixelWidth/ {print $2}'
}

size_of() {
  sips -g pixelWidth -g pixelHeight "$1" 2>/dev/null | awk '/pixelWidth/ {w=$2} /pixelHeight/ {h=$2} END {print w "x" h}'
}

# Screenshots the display of the expected width. The Duo defaults to its folded (black) inner
# display; its cover screen is display 1.
snap() {
  local udid="$1" out="$2" width="$3"
  xcrun simctl io "$udid" screenshot "$out" >/dev/null 2>&1 || true
  [ "$(width_of "$out")" = "$width" ] && return
  xcrun simctl io "$udid" screenshot --display=1 "$out" >/dev/null 2>&1 || true
  [ "$(width_of "$out")" = "$width" ] && return
  echo "No ${width}px-wide display on $udid" >&2
  return 1
}

# Full-framebuffer capture at an exact pixel size.
snap_exact() {
  local udid="$1" out="$2" width="$3" height="$4" got
  xcrun simctl io "$udid" screenshot "$out" >/dev/null
  got="$(size_of "$out")"
  if [ "$got" = "${width}x${height}" ]; then return 0; fi
  echo "Screenshot is ${got}, expected ${width}x${height} ($out)" >&2
  return 1
}

orient_landscape() {
  local udid="$1"
  xcrun simctl ui "$udid" orientation landscapeLeft >/dev/null 2>&1 \
    || xcrun simctl ui "$udid" orientation landscape >/dev/null 2>&1 \
    || echo "Could not set $udid to landscape" >&2
}

prepare() {
  local udid="$1"
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl install "$udid" "$APP"
  xcrun simctl status_bar "$udid" override --time 9:41 --batteryState discharging --batteryLevel 100 \
    --wifiBars 3 --cellularBars 4 --dataNetwork wifi
  # The first launch shows onboarding.
  xcrun simctl launch "$udid" "$BUNDLE_ID" -demoData varied >/dev/null
  sleep 8
  xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
}

prepare_ipad() {
  local udid="$1"
  prepare "$udid"
  orient_landscape "$udid"
  sleep 2
}

prepare_watch() {
  local udid="$1"
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl install "$udid" "$WATCH_APP"
  # watchOS ignores some of the phone status-bar keys. The time is the part that shows on the app.
  xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 >/dev/null 2>&1 || true
}

capture() {
  local udid="$1" device="$2" width="$3" locale="$4"
  shift 4
  local language region currency entry name appearance args out
  read -r language region currency <<< "$(locale_settings "$locale")"
  out="$DIR/out/raw/$locale/$device"
  mkdir -p "$out"
  for entry in "$@"; do
    IFS='|' read -r name appearance args <<< "$entry"
    # With --screens, only those screens, such as `--screens accounts`.
    if [ -n "$SCREENS" ] && [[ "$SCREENS" != *",$name,"* ]]; then continue; fi
    xcrun simctl ui "$udid" appearance "$appearance"
    # shellcheck disable=SC2086
    xcrun simctl launch --terminate-running-process "$udid" "$BUNDLE_ID" \
      -AppleLanguages "($language)" -AppleLocale "$region" -demoData varied -demoCurrency "$currency" $args >/dev/null
    sleep 7
    snap "$udid" "$out/$name.png" "$width"
    echo "  $locale $device $name"
  done
  xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
  xcrun simctl ui "$udid" appearance light
}

capture_ipad() {
  local udid="$1" locale="$2"
  shift 2
  local language region currency entry name appearance args out
  read -r language region currency <<< "$(locale_settings "$locale")"
  out="$DIR/out/raw/$locale/ipad"
  mkdir -p "$out"
  for entry in "$@"; do
    IFS='|' read -r name appearance args <<< "$entry"
    if [ -n "$SCREENS" ] && [[ "$SCREENS" != *",$name,"* ]]; then continue; fi
    orient_landscape "$udid"
    xcrun simctl ui "$udid" appearance "$appearance"
    # shellcheck disable=SC2086
    xcrun simctl launch --terminate-running-process "$udid" "$BUNDLE_ID" \
      -AppleLanguages "($language)" -AppleLocale "$region" -demoData varied -demoCurrency "$currency" $args >/dev/null
    sleep 7
    orient_landscape "$udid"
    sleep 1
    snap_exact "$udid" "$out/$name.png" 2752 2064
    echo "  $locale ipad $name"
  done
  xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
  xcrun simctl ui "$udid" appearance light
}

capture_watch() {
  local udid="$1" locale="$2"
  shift 2
  local language region currency entry name preview out got
  read -r language region currency <<< "$(locale_settings "$locale")"
  out="$DIR/out/raw/$locale/watch"
  mkdir -p "$out"
  for entry in "$@"; do
    IFS='|' read -r name preview <<< "$entry"
    if [ -n "$SCREENS" ] && [[ "$SCREENS" != *",$name,"* ]]; then continue; fi
    xcrun simctl launch --terminate-running-process "$udid" "$WATCH_BUNDLE_ID" \
      -AppleLanguages "($language)" -AppleLocale "$region" -watchPreview "$preview" -demoCurrency "$currency" >/dev/null
    sleep 4
    # One full-screen grab. Ultra 2 is 410×502; a newer 46mm face is 422×514. No bezel.
    xcrun simctl io "$udid" screenshot --mask=ignored "$out/$name.png" >/dev/null
    got="$(size_of "$out/$name.png")"
    case "$got" in
      410x502|422x514) echo "  $locale watch $name ($got)" ;;
      *)
        echo "Watch screenshot is ${got}. App Store Connect wants 410×502 or 422×514, full screen, no bezel." >&2
        echo "Use an Apple Watch Ultra 2 (49mm) simulator, or a watch whose screen is 422×514." >&2
        return 1
        ;;
    esac
  done
  xcrun simctl terminate "$udid" "$WATCH_BUNDLE_ID" 2>/dev/null || true
}

if want iphone || want duo || want ipad; then
  if [ "$BUILD" = 1 ]; then
    echo "==> Building Debug for the iOS simulator"
    xcodebuild -project "$REPO/app/dime.xcodeproj" -scheme dime -configuration Debug \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DERIVED" build -quiet
  fi
  APP="$(find "$DERIVED/Build/Products/Debug-iphonesimulator" -maxdepth 1 -name '*.app' 2>/dev/null | head -1 || true)"
  [ -d "$APP" ] || { echo "No build in $DERIVED; run without --skip-build" >&2; exit 1; }
fi

if want watch; then
  if [ "$BUILD" = 1 ]; then
    echo "==> Building Debug for the watchOS simulator"
    xcodebuild -project "$REPO/app/dime.xcodeproj" -scheme DimeWatch -configuration Debug \
      -destination 'generic/platform=watchOS Simulator' -derivedDataPath "$DERIVED" build -quiet
  fi
  WATCH_APP="$(find "$DERIVED/Build/Products/Debug-watchsimulator" -maxdepth 1 -name 'DimeWatch.app' 2>/dev/null | head -1 || true)"
  [ -d "$WATCH_APP" ] || { echo "No DimeWatch.app in $DERIVED; run without --skip-build" >&2; exit 1; }
fi

if want iphone; then
  IPHONE="$(simulator "Dime Screenshots iPhone" iPhone-17-Pro-Max iOS-26-4)"
  echo "==> iPhone 17 Pro Max ($IPHONE)"
  prepare "$IPHONE"
  for locale in "${LOCALES[@]}"; do
    capture "$IPHONE" iphone 1320 "$locale" "${IPHONE_SCREENS[@]}"
  done
fi

if want duo; then
  DUO="$(simulator "Dime Screenshots Duo" iPhone-Duo iOS-27-1)"
  echo "==> iPhone Duo ($DUO)"
  prepare "$DUO"
  for locale in "${LOCALES[@]}"; do
    capture "$DUO" duo 1398 "$locale" "${DUO_SCREENS[@]}"
  done
fi

if want ipad; then
  # M4 is the 13-inch iPad whose screen is exactly 2752×2064. A later 13-inch with the same
  # resolution is only used when M4 is not installed.
  IPAD="$(simulator_prefer "Dime Screenshots iPad" iOS \
    iPad-Pro-13-inch-M4 iPad-Pro-13-inch-M5 "iPad Pro 13-inch")"
  echo "==> iPad Pro 13-inch landscape ($IPAD)"
  prepare_ipad "$IPAD"
  for locale in "${LOCALES[@]}"; do
    capture_ipad "$IPAD" "$locale" "${IPAD_SCREENS[@]}"
  done
fi

if want watch; then
  # Ultra 2 is 410×502. Newer watches that capture at 422×514 are the fallback. Series 10's
  # 416×496 screen is not an App Store Connect watch size, so a capture at that size fails below.
  WATCH="$(simulator_prefer "Dime Screenshots Watch" watchOS \
    Apple-Watch-Ultra-2-49mm Apple-Watch-Ultra-3-49mm Apple-Watch-Series-11-46mm \
    Apple-Watch-Ultra-49mm Apple-Watch-Series-10-46mm)"
  echo "==> Apple Watch ($WATCH)"
  prepare_watch "$WATCH"
  for locale in "${LOCALES[@]}"; do
    capture_watch "$WATCH" "$locale" "${WATCH_SCREENS[@]}"
  done
fi
