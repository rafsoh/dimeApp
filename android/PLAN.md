# Dime for Android: implementation plan

This file is the source of truth for the Android port. Read it before starting any Android work, and update it in
the same commit as the work. Tick items off, add notes, and log decisions at the bottom.

**Goal:** a Kotlin and Jetpack Compose app that looks and behaves identically to the iOS app.

**Standard:** the best-quality code, simplicity and minimalism at all costs. Fewer lines, fewer types, fewer
settings. Port behaviour, not iOS's workarounds: anything that exists only because of iCloud, Core Data, or
UIKit/SwiftUI limits is left out and noted in Decisions. There is no sync
between iOS and Android. The one cross-platform piece is the backup file, which moves people from iPhone to
Android. Dual-screen and foldable support (iOS "Duo" vertical bar) is out of scope.

**Isolation rules (never break these):**
- Everything Android lives in `android/`. Nothing in `app/`, `fastlane/` or `scripts/` references it.
- The Xcode project lists its files explicitly (no synchronized folders), so `android/` is never in an iOS
  target or the App Store build.
- `.github/workflows/ios.yml` ignores `android/**`. Android CI is `.github/workflows/android.yml`, which runs
  only on `android/**` changes, on Linux.
- Don't copy the iOS asset catalog wholesale (36 MB). Convert only what's used, with the scripts in `tools/`.

---

## How to work on this

### Build, test, screenshots
Gradle's build cache can restore `testDebugUnitTest` without running it, so `-Pscreenshots` may write no
PNGs; add `--rerun` when you need fresh renders. Don't build with `-q` to check for warnings: it hides them.

```sh
cd android
./gradlew :app:assembleDebug                       # build the APK
./gradlew :app:testDebugUnitTest                   # unit tests
./gradlew :app:testDebugUnitTest -Pscreenshots     # also writes PNGs to app/build/screenshots/
```
- Needs JDK 21 and the Android SDK with `platforms;android-37.2` (`local.properties`: `sdk.dir=...`).
- The cloud sandbox has no emulator. **Screenshot tests (Robolectric and Roborazzi) are how you check a
  screen:** render it at iPhone 15 size (`PHONE` qualifier, 393x852 dp at 3x) in light and dark, then compare
  with the iOS screen. The iOS screenshots are in `docs/assets/` (older marketing shots) and on the
  `ci-screenshots` branch (current, from iOS CI).
- `settings.gradle.kts` lists Google's Maven Central mirror first, because `repo.maven.apache.org` returns
  intermittent 404s behind the sandbox proxy.

### Porting conventions
- **Port from the Swift, not from screenshots.** Open the iOS file and match its layout constants (padding,
  sizes, corner radii, font sizes and weights, opacities) one to one. iOS points = dp, and iOS font points = sp.
- **Colours:** `Dime.colors.<name>` mirrors `Color.<Name>` (`ui/theme/Colors.kt`, light and dark from the asset
  catalog). Category colours are hex strings, parsed with `hexColor()`.
- **Font:** Allo only. `appFont(size, weight)` mirrors `Font.app(size:weight:)` (iOS points = sp).
- **Icons:** Iconsax SVGs from the asset catalog are converted by `tools/svg2vector.py` (`R.drawable.ic_*`,
  `R.drawable.tab_*`). SF Symbols can't ship on Android. Draw a close vector by hand
  (`res/drawable/ic_sf_<name>.xml`, see `ic_plus_bold.xml`), or use a Material Symbol, and note which.
- **Settings:** `Keys.<name>` uses the same key and default as the iOS `@AppStorage`. Add keys only when a
  ported screen uses them.
- **Data:** everything goes through `DimeDao` (`data/db/Daos.kt`): flows to read, and atomic operations to
  write. Money is `BigDecimal`: compare with `compareTo` or normalise with `normalized()`, and never use
  `Double` for amounts except in the iOS backup format. Dates are `Instant`; a transaction's day comes from
  its date in the device's zone. Periods and money formatting are in `domain/`.
- **Haptics:** `LocalHapticFeedback` with the closest type, and respect the `haptics` setting.
- **Strings:** English inline for now, then all moved to `strings.xml` in phase 7. Keep the iOS English text
  exactly (it's the key for the 28 translations).
- **iOS sheets** become `ModalBottomSheet`, styled to match (or a full-screen dialog where iOS uses
  `fullScreenCover`). iOS navigation pushes become Navigation Compose destinations.
- **Logic** (money, dates, recurrence, budgets, search parsing, CSV, currency) goes in `domain/` as plain Kotlin
  with unit tests, ported from Swift with the iOS tests (`app/dimeTests/`) as the spec.
- No DI framework: `DimeApplication` holds the singletons (`dao`, `settings`, `backups`).
- **Screens are split in two.** `XScreen()` is stateful: it gets its ViewModel with
  `viewModel { XViewModel(dimeApp().dao, dimeApp().settings) }`. `XContent(state, on…)` is stateless and is
  what screenshot tests render, with `screenshots/Samples.kt` data. ViewModels expose one
  `StateFlow<XState>` (via `combine(...).stateIn(viewModelScope, WhileSubscribed(5_000), initial)`) and plain
  functions for actions. Keep logic that isn't UI in `domain/`, with unit tests.
- **Shared components** go in `ui/components/`, one file each, named after the iOS view where there is one
  (e.g. `CategoryIcon.kt`). Check there before making one.
- **iOS reference screenshots:** `git fetch origin ci-screenshots`, then `git show FETCH_HEAD:pr-219/<file>`
  (and `pr-221`, `pr-197`, ...): current iPhone renders from iOS CI. Compare yours at the same size.

### Parallel work (subagents)
Workstreams that touch separate files can run at the same time. Before starting one:
1. Mark it `[~] in progress (owner: <agent or session>)` here and commit that edit first.
2. Stay inside the listed files or packages. Changes to shared files (`Theme`, `Colors`, `Fonts`, `Settings`,
   `Entities`, `Daos`, `HomeScreen`, the version catalog) should be small, additive, and noted below.
3. Finish with a green `testDebugUnitTest -Pscreenshots` and `assembleDebug`, tick the boxes, and add a line
   to the progress log.

Phase 1 must be done first. After that, phases 2 to 5 can run in parallel, one workstream per agent.

---

## Checklist

Legend: `[x]` done, `[~]` in progress, `[ ]` to do, `[-]` decided against (see decisions).

### Phase 0: Foundation  ✅
- [x] Isolated `android/` Gradle project (AGP 9.5, Kotlin 2.4, Compose BOM 2026.11, Room 2.8, minSdk 26,
      compileSdk 37.2)
- [x] iOS CI ignores `android/**`; Android-only CI workflow
- [x] Theme: every named colour (light and dark), category palette, budget gradient
- [x] Font: Allo only (decided after phase 0; the other fonts and the font setting were removed)
- [x] Icons: 40 Iconsax SVGs converted to vector drawables (`tools/svg2vector.py`)
- [x] Launcher icon (adaptive, from the iOS 1024 px icon)
- [x] Room schema, exported to `app/schemas` (redesigned in phase 1, see below)
- [x] Settings store with the iOS keys and defaults
- [x] iOS-compatible backup JSON codec (Apple reference-date doubles, upper-case UUIDs, `transferID`), with tests
- [x] Recurrence date maths, with tests
- [x] Android Auto Backup and device-transfer rules (database, datastore, `backups/`)
- [x] App shell: `HomeScreen` and `CustomTabBar` (pixel-matched), with placeholder tabs
- [x] JVM screenshot testing (Robolectric and Roborazzi)

### Phase 1: Core data and domain (do before the screens)
- [x] Data model redesigned without iCloud's constraints (`data/db/Entities.kt`):
  - Main is a real account (`"main"`); every transaction has an account and a currency.
  - Amounts are exact `BigDecimal`.
  - The overall budget is the category-less budget (`"overall"`).
  - No stored day or month.
  - Deleting a category or account never deletes transactions.
- [x] `DimeDao`: every query and atomic write. Transfers are saved and deleted whole; deleting a category
      moves or deletes its transactions; Main can't be deleted; Erase All Data.
- [x] Repeating transactions: due occurrences are logged on every foreground (`DimeApplication.catchUp`)
- [x] Periods: day, week (`firstWeekday`), month (`firstDayOfMonth`), year, and shifting (`domain/Periods.kt`)
- [x] Money formatting in each currency's digits, with cents on or off (`domain/Money.kt`, iOS `MoneyFormatter`)
- [x] Backups: iOS-format export (`backupOf`), merging restore as a pure function (`restoreRows`), automatic
      backups every 20 h keeping 14 (`BackupStore`), all tested, including a round trip through the database
- [x] Currencies: converter (exact BigDecimal maths through the USD pivot; unknown rates are excluded and
      counted, never 1:1) and historical daily rates (currency API, then Frankfurter for older days; cached in
      `files/exchange_rates.json`), refreshed on foreground for foreign transactions' days (`domain/currency/`)
- [ ] Main currency change (`MainCurrencyChange.swift`): decide what's needed. Every Android transaction names
      its currency, so changing the main currency converts nothing
- [ ] Backup export and import with the system file picker (UI, with Settings > Backups)
- [ ] First-launch defaults and suggested categories (with the welcome screen, phase 6)
- [ ] Account scopes and the account filter's logic (with Budget and Insights)

### Phase 2: Entering transactions (`ui/transaction/`)
- [x] `TransactionView`: kind menu (and sideways swipe), amount, note (50 characters), date and time, category
      chip, repeat menu with custom intervals, validation ("Missing Amount", note defaults to the category)
- [x] `NumberPad`, both entry types, with the entry state machine in exact decimals (`domain/AmountEntry.kt`)
- [x] Category picker sheet, date and time picker, custom repeat sheet
- [x] Edit and delete, including transfers (both legs), with the shared `ConfirmationSheet`
- [x] Shared: `Glass.kt` (glass tint, `GlassIconButton`), `Sheet.kt` (`DimeSheet`, `SheetHeader`,
      `ConfirmationSheet`), and SF Symbol stand-ins `ic_sf_*`
- [x] Wired to the tab bar's add button and to Log's edit
- [ ] Currency picker and conversion note (`CurrencyPicker.swift`, `ConversionNote.swift`)
- [x] Account picker and the account token on the date line (shown with Main alone, as iOS); Transfer in the kind
      menu once there's a second account, with From → To tokens and swap; transfers made into expenses keep one
      leg; remembering the last account (`lastUsedAccount`)
- [ ] Suggested transactions (`SuggestedTransactions.swift`)
- [ ] Calculator (`showCalculator`, off by default on iOS)
- [ ] Confetti on saving (`confetti` setting)
- [x] Category picker's edit button and "New Category" (with phase 6)
- [ ] Time picker: a Material dialog stands in for iOS's compact wheel; restyle

### Phase 3: Log tab (`ui/log/`)
- [x] `LogView`: summary header (net, income or spent over today … all time: `logInsightsTimeFrame`,
      `logInsightsType`), days with totals, transfers shown once with their route (`domain/Log.kt`)
- [x] Upcoming repeating transactions (`showUpcomingTransactions*`), stop repeating
- [x] Swipe to delete (two thresholds, as iOS), long-press menu, delete confirmation, empty state
- [x] Shared: `TransactionRow`, `CategoryIcon`, `GlassPopoverMenu`, `GlassCapsuleButton`, `EmptyStateView`,
      `ConversionNote` (`ui/components/`)
- [x] Search, as iOS: the capsule grows into the field, the list gives way to the search prompt, then results or
      "No results"; the totals never show while searching, and a search spans every filter
- [x] Pull to search (`PullToSearch.swift`) and the date query language (`TransactionSearchQuery.swift`)
- [x] iOS's filter popover (all, type, day, week, month, category, account, recurring, upcoming), the tag that
      clears it, and each filter's bar over the tab bar (type picker, steppers, Expense/Income and category,
      account); an account's own log counts its transfers
- [x] Balances in the header (net worth, cash balance, account cards), Adjust Balance beside the account filter,
      and a transaction's details beside the log from 700 dp (`LogDetailPane.kt`)
- [ ] Line graph (`LineGraph.swift`, `logViewLineGraph`)
- [ ] Save a day as a photo (`SingleTransactionPhotoView.swift`)
- [ ] Exchange rates fetched in the background reach the log on the next minute tick; make `ExchangeRateStore`
      observable if that's noticeable

### Phase 4: Insights tab (`ui/insights/`)
Matches iOS main as of 2026-12-29 (`InsightsDashboard` in `InsightsView.swift`).
- [x] Week, month, quarter and year periods with a stepper, and custom ranges (`domain/InsightsPeriod.kt`)
- [x] Net worth, or one account's balance in its own currency, with its line (`domain/InsightsOverview.kt`)
- [x] Pace card for a goal or debt (`domain/InsightsPace.kt`); goals and debts card
- [x] Spent, Income and Transfers tiles, which pick what the chart and the cards below show (`insightsSide`)
- [x] Bar charts by day, week, month or year, with a year's bars following the last-day-of-month setting
- [x] Every sheet the iOS cards open. The cash flow sheet is gone: iOS only reaches it from a debug argument
- [x] Two columns when Insights is given 700 dp or more
- [ ] Stepper drag-to-scrub
- [ ] Ask the maintainer: iOS's year forecast extends the daily pace over the months to come, which runs high early
      in a year. Ported faithfully for now
- [ ] Translate the new keys in `untranslatedOnIos` (iOS hasn't translated them either)

### Phase 5: Budget tab (`ui/budget/`)
Ported to today's iOS (an Overall card with a split bar, a 70% ring in the detail; `DonutSemicircle` is no longer used).
- [x] Overview: Overall card and category tiles (left or over, days to go, pace marker, rollover and over-budget icons)
- [x] Detail: ring, rollover chip and sum, days with transactions, period stepper (`GlassStepperCapsule`)
- [x] New and edit (the iOS sentence with capsules, the number pad), delete
- [x] Budget maths in `domain/Budgets.kt` and `BudgetDraft.kt`, tested; the current period is computed from
      `start`, never rolled forward and saved
- [x] Rollover, computed from transactions with iOS's rules (the anchor and balance change only on saving an edit);
      the iOS rollover tests are ported
- [x] Account scope picker and the "from [accounts]" token (scopes already work in the maths)
- [x] Detail's category breakdown and spending chart (reuse Insights' chart and rows)
- [x] Half-height detail sheet that drags to full (`DimePageSheet(expandable = true)`), stepper pinned in view
- [x] Months that start on their last day, and dragging into order (`ReorderGrid.kt`; kept in settings, as iOS's
      `LocalOrder` is)
- [ ] Stepper scrubbing
- [ ] Settings toggle for `budgetViewStyle` (the one-column layout is already read)

### Plan: Goals and debts
- [x] Goals and debts in their own currency, converting or keeping the amounts when it changes; interest once a
      calendar month
- [x] Plan tab with a Budgets, Goals and Debts picker, progress tiles, and Done and Paid Off sections.
- [x] Goal targets, deadlines, monthly progress, opening savings, transfers in and out, and transaction history.
- [x] iOS-style goal and debt creation with a name and icon step, sentence tokens, the Dime keypad, calendar, reminder grid, and live projections.
- [x] Debt balances, charges and payments, interest expenses linked to their payments, recurring transfers, and payoff projections.
- [x] Edit, convert and delete plan accounts, with confirmations, monthly reminders, and the upgrade introduction.
- [x] Room v1-to-v2 migration and iOS-format backup support for goal and debt fields and linked interest.

### Phase 6: Settings, categories, onboarding
- [x] Settings, styled like iOS: currency (searchable), exchange rates, number entry, income tracking, time
      frames, theme, cents, upcoming logs, +/- symbol, haptics, Feature Lab (budget rows, time label), links,
      version (`ui/settings/`)
- [x] Backups: list, back up now, restore, export and import a backup file, with clear messages for empty,
      damaged and newer files
- [x] Import Data: Dime's own CSV export (`domain/DimeCsv.kt`), the way to move from iPhone today; Export Data
      in the same format; Erase Data with iOS's hold-to-erase
- [x] Categories: list, reorder, add and edit (emoji, colour, name, iOS validation), delete with move or
      delete, suggestions (`ui/category/`); the entry picker's edit and New Category
- [x] Welcome and first-launch onboarding with suggested categories (`ui/welcome/`); first-launch defaults
- [x] Main currency change: nothing to convert, since every transaction stores its currency
- [x] Data safety: a damaged database is set aside and restored from the newest backup, never deleted
      (`DatabaseRescue.kt`); failed saves say so (`saving {}`); backups can also go to a folder the person picks
      (`BackupFolder.kt`), stay out of Google's 25 MB copy, and are made before a restore, an erase or an import
- [ ] Hide the tab bar on Settings subpages, as iOS does (it shows on Android)
- [x] Accounts page (`AccountsView.swift`), pushed from Settings like Categories: Main and accounts, reorder,
      swipe to edit or delete, suggestions, New, the name editor; also from the account picker's pencil
- [x] Account icon picker (`AccountIconGrid`), in place of the keyboard as iOS: iOS's 24 icons as Material Symbols
      (`tools/material2vector.py`); a new account's icon follows its name until one is picked
- [x] App lock with the phone's own screen lock (`ui/AppLock.kt`), daily and upcoming-charge reminders
      (`integration/DailyReminders.kt`, `ui/settings/ReminderPages.kt`)
- [x] Account currencies, balances on account rows, and Adjust Balance (`ui/account/BalanceAdjustment.kt`)
- [x] iOS's new onboarding: accounts, categories, reminders, or restoring a backup or CSV (`ui/welcome/`)
- [ ] Alternate app icons, What's New, feature tips, the review prompt, importing other apps' CSV files
- [-] iCloud, Font, Tip Jar (StoreKit), Calculator, Animated Charts, Scan Receipts: not on Android for now

### Phase 7: Platform integration
- [x] Localisation: the 28 iOS languages via `t()` with the iOS keys (`tools/strings2json.py`,
      `Strings.kt`); `TranslationKeysTest` rejects keys iOS doesn't have; per-app language setting. Text
      that iOS itself doesn't translate stays English on both
- [x] Deep links for widget destinations and launcher shortcuts for New Expense and Search.
- [x] Native app widgets for Recent Transactions, Insights, Budget, Compact Budget, Overall Budget, New Expense,
      Quick Add, and Goal or Debt. Configurable widgets store their options separately.
- [x] Quick Add templates in Settings with suggestions and reordering, plus a New Expense Quick Settings tile.
- [ ] Verify widget placement, configuration, and live refresh on a physical Android launcher and lock-screen host.
- [ ] Auto-categoriser and crash reporting

### Phase 8: Release
- [x] Version 1.0.0; release signing from the building machine (`DIME_KEYSTORE` and friends, see
      `app/build.gradle.kts`), checked with a throwaway key; minified release APK and Play bundle build in CI
- [x] CI uploads the debug APK for every pull request (`dime-debug-apk`)
- [x] `./gradlew :app:assemblePreview`: the minified build as "Dime Preview" (`com.rafaelsoh.dime.preview`), for trying on
      a phone that already has Dime. Debug keys differ per machine and per CI run, and Android won't update across keys
- [x] Play listing, English (`fastlane/metadata/android/en-US`), claiming only what Android does
- [x] Privacy policy: Android section (needs the maintainer's review)
- [ ] **Run it on a phone** (no emulator in the cloud sandbox): first launch, add and edit, each tab, backup
      export and import, CSV import from iOS, dark mode, a second language, back gesture, rotation, process death
- [ ] Confirm the application id `com.rafaelsoh.dime` before the first upload (it can't change later)
- [ ] Create the upload key, build `./gradlew :app:bundleRelease` with it, and upload to a Play internal test track
- [ ] Play Console: Data safety form (no data collected or shared; network use is exchange rates only),
      content rating, screenshots
- [ ] Optional iOS change: a "Share backup" button, so iPhone users bring budgets, repeats and category looks too

---

## Decisions

| Date | Decision | Why |
|---|---|---|
| 2026-11-30 | Monorepo folder `android/`, fully isolated from the iOS build and CI | The Swift code is the reference while porting; it can be split out later with `git subtree split` |
| 2026-11-30 | No iOS↔Android sync; backups are JSON-compatible both ways; Android Auto Backup covers new phones | Android has no CloudKit equivalent; this covers what people use iCloud for |
| 2026-11-30 | Look identical to iOS, not Material 3 | Requested. Material is used only for plumbing (text input, sheets), restyled |
| 2026-11-30 | Allo is the only font; no font setting | Maintainer's call. SF fonts can't ship on Android anyway |
| 2026-11-30 | New data model rather than a mirror of Core Data (see phase 1) | Most of Core Data's shape and `DataController` exists for CloudKit. Backups keep the iOS format, so nothing is lost |
| 2026-11-30 | Amounts are `BigDecimal`, stored as decimal text | Exact sums; no Double drift. Doubles appear only in the iOS backup format |
| 2026-11-30 | Deleting a category or account never cascades to transactions | Robustness: data is only deleted when the user explicitly chooses it |
| 2026-11-30 | No restore suggestion after apparent data loss, and no relinking of lost accounts | They repaired iCloud sync failures, which can't happen here |
| 2026-11-30 | Manual DI through `DimeApplication` | The app is small; no need for Hilt's build cost |
| 2026-11-30 | minSdk 26 | Variable fonts and java.time |
| 2026-11-30 | Screenshot tests on the JVM (Robolectric and Roborazzi) | No emulator in the cloud sandbox; also gives CI visual artifacts |
| 2026-12-02 | Account icons are Material Symbols Rounded (weight 500, Apache 2.0), one per iOS SF Symbol, stored under the iOS names | SF Symbols can't ship; one consistent set beats hand-drawn stand-ins, and backups keep iOS's names |
| 2026-12-11 | Native RemoteViews widgets and a Quick Settings tile | Android launchers host resizable AppWidgets. Keyguard hosts can offer compact variants where the platform supports them. |
| 2026-12-29 | Widgets are drawn as pictures under tap targets, not built from Android views | Views in a launcher can't use Allo, measure text or place rows by size. The drawing carries a description for TalkBack |
| 2026-12-11 | Goal and debt reminders use local monthly alarms and notification permission | Android delivers inexact alarms when the device allows, with separate settings per goal and debt. |
| 2026-12-02 | Every page sheet is `DimePageSheet`: it stops 10 dp under the status bar like iOS's large sheets, and `expandable` opens it at half height (iOS `[.medium, .large]`) | Raw `ModalBottomSheet`s with zeroed insets ran under the status bar |

## Open questions for the maintainer
- Package and application id: currently `com.rafaelsoh.dime`. Confirm before the first Play Store upload, since
  it can't change afterwards.
- Alternate app icons: Android launchers handle these poorly (activity-alias restarts the app). Keep or drop?
- Sentry on Android: yes or no?

## Progress log

- 2026-12-29: Widgets redrawn to match iOS (`integration/WidgetRenderer.kt`). Each is one drawing (`WidgetPen.kt`) at the exact
  size its launcher gives, with tap targets laid over it: launchers don't load an app's fonts in widgets, and the old
  layouts sized themselves for a phone on its side. `WidgetScreenshotTest` draws them as a launcher would, and writes the
  widget picker's previews (`res/drawable-xxhdpi` and `-night-xxhdpi`) to `build/screenshots/widget-previews`; copy
  them over when a widget's look changes. The picker's names and descriptions are English only.

- 2026-12-29: Taps show a soft round-cornered fill everywhere (`ui/theme/TapHighlight.kt`, provided as `LocalIndication`),
  not Android's ripple, which filled the rectangle of anything not clipped to a shape. A label that's only text uses
  `labelHighlight()`, and cards and menus set how far their rows' fill reaches.

- 2026-12-29: Fixes from the first run on a phone. Pages read the clock as they're worked out, never before
  (`ui/Live.kt`): against an earlier reading, an entry just saved counts as still to come. `SettingsStore.all` is one
  flow for good; as a getter it made `MainActivity` redraw nonstop. The welcome page is laid out in full from the first
  frame, onboarding ends on the home screen without opening an entry (iOS is changing too), and one-line text
  ellipsizes. Opening Dime no longer replaces a reminder Android is about to deliver.

- 2026-12-29: Launch sweep: data safety, account currencies, app lock, reminders, onboarding, and layouts for seven
  window sizes (`LayoutSweepTest`). From 600 dp wide the tab bar is a side rail (`SideRail`), pages keep to a column
  (`pageColumn`), and short windows put the number pad beside the entry (`EntryPage`). Run `:app:lintDebug` before a
  release: JVM tests don't catch APIs newer than minSdk, such as `LocalDate.EPOCH`.

- 2026-12-29: Budgets, Plan and Log brought up to iOS main: budget accounts, last-day months, dragging into order,
  goal and debt currencies, pull to search, date and amount search, Balances, and tablet layouts (three or four
  columns in Plan, two panes in Log). Tablet screenshots use `TABLET` and `TABLET_UPRIGHT`. Shared files touched:
  `Daos.kt` (`saveTransfer`, `saveSavings`), `CategoryPicker.kt`, `CategoryIcon.kt`, `Settings.kt`.

- 2026-12-11: Built out Android Plan with goals and debts, added native widgets, Quick Add templates, a Quick
  Settings control, and the Room migration for savings and linked interest. Added ledger, migration, widget
  layout and Plan screenshot coverage.

- 2026-12-08: Centred Log search empty states between the search bar and keyboard, and fixed rounded ring caps
  in the Budget and Insights detail sheets.
- 2026-12-02: Parity pass against iOS: transfers and the account token on the add page, the Accounts page, the
  Log's filter popover and bars and its search states, every Insights sheet route and the account scope, and
  page sheets that respect the status bar (half height for budget and Insights details), and the account icon
  picker. 257 tests, no warnings.
- 2026-12-01: Settings, categories, onboarding and translations merged; release setup done. Every tab is
  ported. 220 tests, no warnings. What's left for 1.0 is device testing and the Play Console steps.
- 2026-12-01: Budget tab merged and wired in. All four tabs are ported. Cleared the build's deprecation
  warnings (bottom sheet state, the note field moved to `TextFieldState`). 145 tests, no warnings.
- 2026-11-30: PR #237 merged: foundation, data, Log, transaction entry and Insights.
- 2026-11-30: Insights tab merged and wired in (matches today's iOS cards). 115 tests.
- 2026-11-30: Transaction entry merged and wired in. Merged the two agents' duplicate glass menus and delete
  confirmations into one each; moved the "Missing Amount" timer from the ViewModel to the screen, which made a
  racy test deterministic. 93 tests.
- 2026-11-30: Log tab merged (matches iOS closely; search and filter deferred). Fixed repeating transfers
  logging pairs that shared one transfer id. 69 tests.
- 2026-11-30: Phase 1's core done: new data model, DAO, backups, periods, money formatting, currency
  conversion with historical rates; 52 tests.
- 2026-11-30: Allo-only font.
- 2026-11-30: Phase 0 done. The shell builds, 9 unit tests pass, and screenshot tests render the home screen
  with the tab bar matching iOS.
