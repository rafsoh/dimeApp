# Dime for Android: implementation plan

This file is the source of truth for the Android port. Read it before starting any Android work, and update it in
the same commit as the work. Tick items off, add notes, and log decisions at the bottom.

**Goal:** a Kotlin and Jetpack Compose app that looks and behaves identically to the iOS app. There is no sync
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
- **Fonts:** `appFont(size, weight)` mirrors `Font.app(size:weight:)`. `appFont(TextStyleSize.X)` mirrors
  `Font.app(.x)`. The user's font choice comes through `LocalAppFont`.
- **Icons:** Iconsax SVGs from the asset catalog are converted by `tools/svg2vector.py` (`R.drawable.ic_*`,
  `R.drawable.tab_*`). SF Symbols can't ship on Android. Draw a close vector by hand
  (`res/drawable/ic_sf_<name>.xml`, see `ic_plus_bold.xml`), or use a Material Symbol, and note which.
- **Settings:** `Keys.<name>` uses the same key and default as the iOS `@AppStorage`. Add new keys there.
- **Haptics:** `LocalHapticFeedback` with the closest type, and respect the `haptics` setting.
- **Strings:** English inline for now, then all moved to `strings.xml` in phase 7. Keep the iOS English text
  exactly (it's the key for the 28 translations).
- **iOS sheets** become `ModalBottomSheet`, styled to match (or a full-screen dialog where iOS uses
  `fullScreenCover`). iOS navigation pushes become Navigation Compose destinations.
- **Logic** (money, dates, recurrence, budgets, search parsing, CSV, currency) goes in `domain/` as plain Kotlin
  with unit tests, ported from Swift with the iOS tests (`app/dimeTests/`) as the spec.
- No DI framework: `DimeApplication` holds the singletons. ViewModels take repositories in their constructor.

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
- [x] Fonts: all six iOS choices. SF Pro Rounded and SF Pro are replaced by Google Sans Flex (roundness
      axis 100 and 0); Allo, Atkinson, Fraunces and Geist Pixel are bundled
- [x] Icons: 40 Iconsax SVGs converted to vector drawables (`tools/svg2vector.py`)
- [x] Launcher icon (adaptive, from the iOS 1024 px icon)
- [x] Room schema = Core Data MainModel 7 (Account, Category, Transaction, Budget, MainBudget,
      TemplateTransaction), schema exported to `app/schemas`
- [x] Settings store with the iOS keys and defaults
- [x] iOS-compatible backup JSON codec (Apple reference-date doubles, upper-case UUIDs, `transferID`), with tests
- [x] Recurrence date maths, with tests
- [x] Android Auto Backup and device-transfer rules (database, datastore, `backups/`)
- [x] App shell: `HomeScreen` and `CustomTabBar` (pixel-matched), with placeholder tabs
- [x] JVM screenshot testing (Robolectric and Roborazzi)

### Phase 1: Core data and domain (do before the screens)
- [ ] `DimeRepository`: transactions, categories, accounts, budgets, templates, in Kotlin flows
      (port `DataController.swift`, skipping everything about CloudKit, sync dedupe and integrity logging)
- [ ] First-launch defaults and the default categories (`ContentView.onAppear`, `WelcomeSheetView`)
- [ ] Recurring transactions: log due occurrences on launch and resume (`updateRecurringTransactions`)
- [ ] Time frames: week start (`firstWeekday`), month start (`firstDayOfMonth`), day/week/month/year ranges
- [ ] Money formatting: currency symbol, cents on/off (`showCents`), sign (`showExpenseOrIncomeSign`),
      abbreviations (port from `Helper.swift` and `ViewExtension.swift`)
- [ ] Money summing (port `MoneySummingEquivalenceTests`)
- [ ] Currencies: `CurrencyConverter`, `CurrencyPreferences`, `ExchangeRateStore` (jsDelivr currency API,
      cached, with offline fallback), main currency change (`MainCurrencyChange.swift`)
- [ ] Accounts: Main plus user accounts, transfers (two legs sharing `transferId`), account scopes
      (`Accounts.swift`)
- [ ] Backup restore that merges (port `BackupStore.restore`: match by id, then name or emoji, never remove),
      automatic daily backups to `files/backups/` keeping 14, export and import with the system file picker
- [ ] Port the iOS logic tests: `CurrencyPreferencesTests`, `BackupRoundTripTests`, `AccountsTests`,
      `MoneySummingEquivalenceTests` and the rest of `app/dimeTests/` that isn't about Core Data or CloudKit

### Phase 2: Entering transactions (`ui/transaction/`)
- [ ] `TransactionView`: expense/income toggle, amount display, note field, date and time row, category chip,
      repeat button, delete key (`TransactionView.swift`)
- [ ] `NumberPad` with both number entry types (`NumberPad.swift`, `numberEntryType`)
- [ ] Category picker sheet (`TransactionCategoryPicker.swift`)
- [ ] Date and time picker, recurring options sheet
- [ ] Currency picker and conversion note (`CurrencyPicker.swift`, `ConversionNote.swift`)
- [ ] Account picker and transfers
- [ ] Suggested transactions (`SuggestedTransactions.swift`)
- [ ] Edit and delete existing transactions, including the delete confirmation (`DeleteTransactionAlert`)
- [ ] Confetti on the first save (`confetti` setting)

### Phase 3: Log tab (`ui/log/`)
- [ ] `LogView`: grouped by day with totals, header summary, time frame (`logTimeFrame`), line graph option
      (`LineGraph.swift`)
- [ ] Upcoming recurring transactions section (`showUpcomingTransactions*`)
- [ ] Swipe actions and context menu (edit, delete, duplicate)
- [ ] Search with pull to search (`PullToSearch.swift`) and the query language (`TransactionSearchQuery.swift`,
      with tests)
- [ ] Account filter
- [ ] Empty states

### Phase 4: Insights tab (`ui/insights/`)
- [ ] Header: period picker (week, month, year), net total, spent per day
- [ ] Income and expense summary blocks (`InsightsSummaryBlock.swift`)
- [ ] Bar chart drawn on Canvas to match iOS, with the dashed average line and selection
- [ ] Category breakdown bar and legend, category list, drill-down into transactions
- [ ] Account filter (`InsightsAccountFilter`)
- [ ] Insights styles (`InsightsStyle.swift`)

### Phase 5: Budget tab (`ui/budget/`)
- [ ] Overview: overall budget semicircle gauge (`DonutSemicircle.swift`), category budget grid
      (`BudgetView.swift`, `BudgetModel.swift`)
- [ ] Budget detail view and its transactions
- [ ] New and edit budget flow (`NewBudgetView.swift`): amount, period, start date, colour, rollover, account scope
- [ ] Budget style toggle (`budgetViewStyle`)

### Phase 6: Settings and the rest (`ui/settings/`, `ui/category/`, `ui/accounts/`)
- [ ] `SettingsView` list, styled like iOS (`SettingsView.swift`, `SettingsSubviewModifier.swift`)
- [ ] Categories: list, reorder, add and edit (emoji, colour, name), delete (move or delete the transactions)
      (`CategoryView.swift`)
- [ ] Accounts management (`AccountsView.swift`), accounts intro sheet
- [ ] Appearance (light, dark, system), Font, Haptics, Number entry, Week and month start, Currency,
      Exchange rates, Upcoming, Quick Add templates
- [ ] App lock with BiometricPrompt (`Authentication.swift`, `AppLockView`)
- [ ] Notifications: daily reminder with WorkManager or AlarmManager, POST_NOTIFICATIONS permission
      (`SettingsNotificationView.swift`)
- [ ] Backups screen (`SettingsBackupsView.swift`), Export CSV (`ExportPeriodSheet.swift`), Erase data
- [ ] CSV import (`CSVImport.swift`, `ImportDataView.swift`), with tests
- [ ] Welcome and onboarding (`WelcomeSheetView.swift`), What's New (`UpdateSheet.swift`), feature tips
- [ ] Toasts (`AlertToast.swift`, only the styles that are used)
- [ ] Alternate app icons with activity-alias (`SettingsAppIconView.swift`), if worth it
- [-] iCloud settings (`SettingsCloudView.swift`): no sync on Android, so this is replaced by the backups screen
- [ ] Feature lab (`SettingsFeatureLabView.swift`): decide which experiments to carry over

### Phase 7: Platform integration
- [ ] Deep links `dimeapp://newExpense|search|insights|budget|quickAdd` (intent filter already declared)
- [ ] Home screen shortcuts (iOS quick actions): New Expense, Search
- [ ] Glance widgets: Budget, Main budget, Insights, Quick Add, Recent transactions, New expense
      (`ExpenditureWidget/`)
- [ ] App Shortcuts (`shortcuts.xml`) in place of App Intents, for New Transaction and Get Insights at most
- [ ] Localisation: convert `app/Localizations/*.lproj` (`.strings` and `.stringsdict`) to `values-*/strings.xml`
      and plurals with a script in `tools/`; move all inline strings to resources
- [ ] Auto-categoriser: port the rule-based part of `AutoCategorizer.swift`. On-device AI (FoundationModels) has
      no Android equivalent on most devices, so it's left out unless Gemini Nano is worth it later
- [ ] Crash reporting (Sentry Android SDK, same project), if wanted

### Phase 8: Polish and release
- [ ] Side-by-side screenshot review of every screen against iOS, light and dark
- [ ] Animations: match the iOS springs and easings where they're visible (sheet presentation, number pad,
      tab switches are instant)
- [ ] Accessibility: content descriptions, font scaling up to the iOS xxxLarge equivalent, TalkBack order
- [ ] Performance: baseline profile, R8 rules, subset Google Sans Flex (3.9 MB) to the needed axes and glyphs
- [ ] Release signing, Play Store listing (`fastlane/metadata` text can be reused), privacy policy link
- [ ] Android-specific edge cases: process death, configuration changes, back gesture on every screen

---

## Decisions

| Date | Decision | Why |
|---|---|---|
| 2026-11-30 | Monorepo folder `android/`, fully isolated from the iOS build and CI | The Swift code is the reference while porting; it can be split out later with `git subtree split` |
| 2026-11-30 | No iOS↔Android sync; backups are JSON-compatible both ways; Android Auto Backup covers new phones | Android has no CloudKit equivalent; this covers what people use iCloud for |
| 2026-11-30 | Look identical to iOS, not Material 3 | Requested. Material is used only for plumbing (text input, sheets), restyled |
| 2026-11-30 | Google Sans Flex in place of SF Pro Rounded and SF Pro | SF fonts are Apple-licensed. Its ROND axis gives the rounded look; it's OFL |
| 2026-11-30 | Room with UUID string primary keys, foreign keys with the Core Data deletion rules | Fresh store, no migration history needed; ids match backup refs |
| 2026-11-30 | Amounts stay `Double` | Same as iOS, so totals and backups match exactly |
| 2026-11-30 | Manual DI through `DimeApplication` | The app is small; no need for Hilt's build cost |
| 2026-11-30 | minSdk 26 | Variable fonts and java.time |
| 2026-11-30 | Screenshot tests on the JVM (Robolectric and Roborazzi) | No emulator in the cloud sandbox; also gives CI visual artifacts |

## Open questions for the maintainer
- Package and application id: currently `com.rafaelsoh.dime`. Confirm before the first Play Store upload, since
  it can't change afterwards.
- Alternate app icons: Android launchers handle these poorly (activity-alias restarts the app). Keep or drop?
- Sentry on Android: yes or no?

## Progress log
- 2026-11-30: Phase 0 done. The shell builds, 9 unit tests pass, and screenshot tests render the home screen
  with the tab bar matching iOS.
