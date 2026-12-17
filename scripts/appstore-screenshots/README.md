# App Store screenshots

`capture.sh` writes raw screens to `out/raw/<locale>/{iphone,duo,ipad,watch}/`. `generate.sh` only composes screenshots from those captures. It does not build the app or launch the simulators, so once a locale has been captured you can re-compose it — after editing `captions.json` or `compose.swift`, for example — without running `capture.sh` again.

From the repo root, on a Mac with Xcode:

```bash
scripts/appstore-screenshots/capture.sh
scripts/appstore-screenshots/generate.sh
```

Both scripts take locale codes to run a subset. With no arguments they use every locale in `locales.sh`.

```bash
scripts/appstore-screenshots/capture.sh en-GB uk hi
scripts/appstore-screenshots/generate.sh en-GB ta-IN ur-PK
```

`capture.sh` also takes `--skip-build` and `--only iphone|duo|ipad|watch`. `--only` accepts a comma-separated list (`--only ipad,watch`). `--screens` limits which screens are captured (`--screens log,budgets`).

`generate.sh` reads `out/raw/<locale>/` and writes `fastlane/screenshots/<locale>/`. iPhone captures are required. `duo/`, `ipad/` and `watch/` are added when those directories exist. The widgets tile (`09-widgets`) is included only when `widgets/<locale>.png` exists (1320×2868). Locales without that file skip it.

`deliver` (see `fastlane upload_screenshots`) tells the devices apart by pixel size, so iPhone, iPad and Watch files live in the same locale folder. Nothing here uploads to App Store Connect.

`es-MX` and `fr-CA` are not captured on their own. `generate.sh` copies the `es-ES` and `fr-FR` screenshots into those folders when the source folder is already present, including any iPad and Watch files.

## iPhone and iPhone Duo

Unchanged. iPhone 17 Pro Max captures are 1320px wide and composed onto the 6.3" iPhone size (1206×2622). Duo captures are 1398×2034, framed as the cover screen.

## iPad Pro 13" landscape

For 3.2.3 the iPad set is landscape, in a space-black iPad Pro 13" (M4) frame: uniform aluminum bezel, a light edge, continuous corners, a soft drop shadow, and the front camera centered on the top bezel (that camera sits on the landscape edge). The caption is one row above the iPad — the same squircle, type and palette as the iPhone tiles — so the UI stays large. The log tile uses the first line of the hero caption (`Private by design.` and its translations).

`capture.sh --only ipad` boots an iPad Pro 13-inch (M4) simulator, turns it to landscape, and captures Log, Add, Insights, Budgets, Accounts, Settings, Dark mode and the categories sheet. Raw files are `out/raw/<locale>/ipad/<screen>.png` at **2752×2064**.

`generate.sh` writes `ipad-01-log-2752x2064.png` through `ipad-08-insights-2752x2064.png`.

**2752×2064 is the only iPad size this exports.** That is App Store Connect's 13-inch iPad slot (portrait is 2064×2752; this set is landscape). When the 12.9-inch slot (2732×2048) is left empty, App Store Connect scales the 13-inch screenshots for the 12.9-inch, 11-inch and smaller iPads. 2732×2048 is a different device slot. Uploading a second, scaled set is not required, and `deliver` would treat it as the older 12.9-inch display, so it is not generated.

The framed iPad is drawn by `compose.swift`. `swiftc` and AppKit are not on the Linux CI image; compile and look at one rendered tile on a Mac (`generate.sh en-GB` once `out/raw/en-GB/ipad/` exists) before uploading.

## Apple Watch

The Watch app (DimeWatch, merged in #349) is captured with `-watchPreview`, which loads sample data in the simulator. `capture.sh --only watch` prefers an Apple Watch Ultra 2 (49mm). App Store Connect accepts a raw full-screen capture at **410×502** (Ultra) or **422×514**, with no case and no caption. `compose.swift` checks the size, flattens any transparent corners onto black, and copies the pixels through. A 416×496 Series 10 frame is rejected: it is not one of those two sizes.

Screens, in order:

| File | Preview | What it shows |
| --- | --- | --- |
| `log` | `home` | The transaction log |
| `entry` | `amount` | Quick entry keypad |
| `review` | `review` | Amount, category and account before saving |
| `accounts` | `accounts` | Account picker |

Output names look like `watch-01-log-410x502.png`. `-demoCurrency` scales the sample amounts the same way the iPhone demo data does, and `-AppleLanguages` / `-AppleLocale` localize dates and the strings the watch bundle has (the iPhone `Localizable.strings` is copied into DimeWatch). Sample merchant names in the preview stay in English.

The Watch app has no budgets screen; budgets are captured on iPhone and iPad. The circular New Expense complication cannot be placed on a watch face from `simctl`, and App Store Connect's watch slot is the full-screen app, so the complication is not captured.

## After the 3.2.3 UI fixes merge

On a Mac, from the repo root, once the in-flight UI bug-fix PRs are in:

```bash
scripts/appstore-screenshots/capture.sh --only ipad,watch en-GB
scripts/appstore-screenshots/generate.sh en-GB
```

Check `fastlane/screenshots/en-GB/ipad-*.png` and `watch-*.png`, then capture the other locales. Upload later with `fastlane upload_screenshots` when you mean to. Do not run that as part of generating the files.
