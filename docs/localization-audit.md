# Localization audit

Phase 1 for iOS 3.1.3. Nothing in this pass is translated. Android was not changed.

The shipping catalog is `app/Localizations/<language>.lproj` (`Localizable.strings`, `Localizable.stringsdict`, `InfoPlist.strings`) and `app/ExpenditureWidget/<language>.lproj/WidgetConfiguration.strings`. There is no `Localizable.xcstrings`. English is the source: 696 string keys, 11 plural keys, 51 widget-configuration keys, and 3 permission keys, in 29 languages (`knownRegions` besides Base). `tools/check_localizations.py` checks that every locale has those English keys, the same format specifiers, and the plural categories that language uses. It does not notice a Swift string that never became a key.

## Marketing version

`MARKETING_VERSION` is **3.1.3** on dime, ExpenditureWidgetExtension, BudgetIntent, and BudgetIntentUI, Debug and Release. This change does not edit `CURRENT_PROJECT_VERSION`. The branch was cut when that build was 21; main is 23, and merging keeps 23. The TestFlight workflow chooses the next build number when it uploads.

## Counts

**199 distinct user-facing strings** are hardcoded. **184** are missing keys: the call already uses `Text`, `LocalizedStringKey`, `String(localized:)`, `NSLocalizedString`, or an alert, menu, widget, or App Intents API, and the key is not in the catalog. **15** are not localizable: the sentence is concatenated, or a number is formatted by hand, so a translator cannot reorder it.

Those 199 strings are the untranslated UI count for every language in the table. English shows the source. The other 28 show English.

No catalog key is missing in any language. A value equal to English is counted when letters remain after format tokens (`%@`, `%lld`, and the rest) are removed. Most of those matches are the same word in that language. The values that should not stay English are under the second table.

| Language | Catalog keys missing | Values identical to English | Widget labels identical to English | Hardcoded UI strings shown in English |
| --- | ---: | ---: | ---: | ---: |
| bn | 0 | 0 | 0 | 199 |
| de | 0 | 8 | 1 | 199 |
| es | 0 | 1 | 0 | 199 |
| fr | 0 | 21 | 1 | 199 |
| gu | 0 | 0 | 0 | 199 |
| hi | 0 | 0 | 0 | 199 |
| id | 0 | 12 | 0 | 199 |
| it | 0 | 3 | 1 | 199 |
| ja | 0 | 0 | 0 | 199 |
| kn | 0 | 0 | 0 | 199 |
| ko | 0 | 0 | 0 | 199 |
| ml | 0 | 0 | 0 | 199 |
| mr | 0 | 0 | 0 | 199 |
| ms | 0 | 6 | 0 | 199 |
| nl | 0 | 11 | 3 | 199 |
| or | 0 | 0 | 0 | 199 |
| pa | 0 | 0 | 0 | 199 |
| pt-BR | 0 | 3 | 0 | 199 |
| ru | 0 | 0 | 0 | 199 |
| ta | 0 | 0 | 0 | 199 |
| te | 0 | 0 | 0 | 199 |
| th | 0 | 0 | 0 | 199 |
| tr | 0 | 3 | 0 | 199 |
| uk | 0 | 0 | 0 | 199 |
| ur | 0 | 0 | 0 | 199 |
| vi | 0 | 1 | 0 | 199 |
| zh-Hans | 0 | 0 | 0 | 199 |
| zh-Hant | 0 | 0 | 0 | 199 |

Permission strings in `InfoPlist.strings` (`NSFaceIDUsageDescription`, `NSCameraUsageDescription`, `NSPhotoLibraryAddUsageDescription`) exist in all 29 locales. None of those translations is still the English sentence.

| Language | Identical keys | Judgment |
| --- | --- | --- |
| de | Budgets, System, Version %@ (%@), Budget, Backups, Version %@, Bus, Cappuccino. Widget label: Budget | Shared spelling, or the loanword the app already uses |
| es | General | Same word |
| fr | Transport, Budgets, Notifications, 1 minute, 5 minutes, 15 minutes, Off, On, Type 1, Type 2, Version %@ (%@), Budget, net, Source, Version %@, Bus, Type, 1 transaction, %lld transactions, Cappuccino, Note. The plural forms `transaction` / `transactions` match French. Widget label: Budget | **Off** and **On** are still English (2). Type 1 and Type 2 need a native read. The rest match French spelling |
| id | Sneakers, Edit, Jan, Apr, Jul, Data, Template, Bus, Rollover, Transfer, Font, Cappuccino | Loanwords, or the usual abbreviations (Januari, April, Juli) |
| it | Budget, Font, Cappuccino. Widget label: Budget | Loanwords |
| ms | Edit, Jan, Apr, Jul, Data, Cappuccino | Loanwords or abbreviations |
| nl | Sneakers, week, weekNewBudget (value `week`), Type 1, Type 2, Budget, in %@, Recent, Lunch, Bus, Cappuccino. Widget labels: Week, Budget, Week | Type 1 and Type 2 need a native read. `week` is Dutch |
| pt-BR | Pets, Backups, Cappuccino | Loanwords |
| tr | net, Transfer, Net | Loanwords |
| vi | Cappuccino | Loanword |
| bn, gu, hi, ja, kn, ko, ml, mr, or, pa, ru, ta, te, th, uk, ur, zh-Hans, zh-Hant | none | 0 identical values |

Russian has two keys that are not in English and are not referenced by the app: `left %@ ago` and `over %@ ago`.

`app/dime/Views/Localizable.strings` is an old genstrings dump. It is not in the Xcode project and does not ship.

Screenshot seed data under `#if DEBUG` in `DataController.swift` (`DemoLocale`, launch argument `-demoData`) is hand-written for a few languages. It is not the shipping catalog and is not in the table below.

## Strings

**Missing key** means all 28 translated locales show the English source until the key exists. **Not localizable** means the call does not look up one stable sentence. Every call site is listed.

| String | Location | Status | Shown in English | Fix |
| --- | --- | --- | --- | --- |
| \(budget.conversion.approximatePrefix)\(formatter.money(snapshot.difference)) \(budget.amountWord) | `app/ExpenditureWidget/BudgetWidget.swift:242` | Not localizable | all 28 locales | Localized pieces are concatenated in English order. One format string so the amount, sign, and word can move. |
| \(Int((budget.snapshot.share * 100).rounded()))% | `app/ExpenditureWidget/BudgetWidget.swift:273` | Missing key | all 28 locales | Add `%lld%%` to `Localizable.strings`. Swift looks the sentence up as `%lld%`, and a strings file stores a literal percent as `%%`. Translate all 28 locales. |
| \(verb) \(String(localized: "this week")) | `app/ExpenditureWidget/InsightsWidget.swift:310` | Not localizable | all 28 locales | The verb and the period are translated separately and joined in English order. One key per phrase (`Spent this week`, `Earned this month`). |
| \(verb) \(String(localized: "this month")) | `app/ExpenditureWidget/InsightsWidget.swift:312` | Not localizable | all 28 locales | The verb and the period are translated separately and joined in English order. One key per phrase (`Spent this week`, `Earned this month`). |
| \(verb) \(String(localized: "this year")) | `app/ExpenditureWidget/InsightsWidget.swift:314` | Not localizable | all 28 locales | The verb and the period are translated separately and joined in English order. One key per phrase (`Spent this week`, `Earned this month`). |
| No transactions | `app/ExpenditureWidget/InsightsWidget.swift:505`<br>`app/dime/Views/BudgetView.swift:694`<br>`app/dime/Views/InsightsView.swift:2348`<br>`app/dime/Views/InsightsView.swift:2417`<br>`app/dime/Views/InsightsView.swift:2448` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| \(Int((category.percent * 100).rounded()))% | `app/ExpenditureWidget/InsightsWidget.swift:524` | Missing key | all 28 locales | Add `%lld%%` to `Localizable.strings`. Swift looks the sentence up as `%lld%`, and a strings file stores a literal percent as `%%`. Translate all 28 locales. |
| \(budget.emoji ?? "") \(budget.conversion.approximatePrefix)\(BudgetFormatter.current.money(budget.snapshot.difference)) \(budget.amountWord) | `app/ExpenditureWidget/LockBudgetWidget.swift:44` | Not localizable | all 28 locales | Localized pieces are concatenated in English order. One format string so the amount, sign, and word can move. |
| ADD\nBUDGET | `app/ExpenditureWidget/MainBudgetWidget.swift:68` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| \(entry.conversion.approximatePrefix)\(totalSign)\(formatter.string(abs(entry.amount))) \(typeText) \(periodText) | `app/ExpenditureWidget/RecentTransactionsWidget.swift:236` | Not localizable | all 28 locales | Localized pieces are concatenated in English order. One format string so the amount, sign, and word can move. |
| Delete last digit | `app/dime/Components/Transactions/NumberPad.swift:535` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Edit Categories | `app/dime/Components/Transactions/TransactionCategoryPicker.swift:135`<br>`app/dime/Components/Transactions/TransactionCategoryPicker.swift:164` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Choose category | `app/dime/Components/Transactions/TransactionCategoryPicker.swift:54` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Are you enjoying using Dime so far? | `app/dime/ContentView.swift:447` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Yes | `app/dime/ContentView.swift:448` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No | `app/dime/ContentView.swift:455` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Would you like to tell us what we could improve? | `app/dime/ContentView.swift:459` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Send feedback | `app/dime/ContentView.swift:460` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Dime feedback | `app/dime/ContentView.swift:461` | Not localizable | all 28 locales | Mail subject built in code. `String(localized:)` with the domain and code as `%@`. |
| Not now | `app/dime/ContentView.swift:467` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Changes made since \(date) haven't reached iCloud yet, so they're only on this device. Dime will keep trying. | `app/dime/Data/DataController.swift:252` | Missing key | all 28 locales | Add `Changes made since %@ haven't reached iCloud yet, so they're only on this device. Dime will keep trying.` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Name | `app/dime/Shortcuts/ShortcutsEntities.swift:145`<br>`app/dime/Shortcuts/ShortcutsEntities.swift:215`<br>`app/dime/Shortcuts/ShortcutsEntities.swift:283`<br>`app/dime/Shortcuts/ShortcutsEntities.swift:481` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Emoji | `app/dime/Shortcuts/ShortcutsEntities.swift:148`<br>`app/dime/Shortcuts/ShortcutsEntities.swift:218`<br>`app/dime/Shortcuts/ShortcutsEntities.swift:286` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| without a readable date | `app/dime/Utilities/CSVImport.swift:481` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| without a readable amount | `app/dime/Utilities/CSVImport.swift:482` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Column %lld | `app/dime/Utilities/CSVImport.swift:64` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Delete contents | `app/dime/Views/AccountsView.swift:1248` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Both sides of any transfers will be deleted. | `app/dime/Views/AccountsView.swift:1255` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Transfers that would start and end in \(destination.name) will be deleted. | `app/dime/Views/AccountsView.swift:1257` | Missing key | all 28 locales | Add `Transfers that would start and end in %@ will be deleted.` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Delete Account | `app/dime/Views/AccountsView.swift:1261` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| What should happen to this account’s Quick Add templates? | `app/dime/Views/AccountsView.swift:1274` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| What should happen to this account’s transactions and Quick Add templates? | `app/dime/Views/AccountsView.swift:1277` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| This account has 1 transaction. What should happen to it? | `app/dime/Views/AccountsView.swift:1280` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| This account has \(count) transactions. What should happen to them? | `app/dime/Views/AccountsView.swift:1282` | Missing key | all 28 locales | Add `This account has %lld transactions. What should happen to them?` (`count` is an Int) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| \(period.name) · ended | `app/dime/Views/BudgetModel.swift:292` | Missing key | all 28 locales | Add `%@ · ended` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Spent \(f.money(spent)) of \(f.whole(amount)) in \(period.name) | `app/dime/Views/BudgetModel.swift:323` | Missing key | all 28 locales | Add `Spent %@ of %@ in %@` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Spent \(f.money(spent)) of \(f.whole(amount)) · resets \(period.resetText) | `app/dime/Views/BudgetModel.swift:325` | Missing key | all 28 locales | Add `Spent %@ of %@ · resets %@` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Opens the overall budget | `app/dime/Views/BudgetView.swift:264` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| More | `app/dime/Views/BudgetView.swift:533`<br>`app/dime/Views/BudgetView.swift:558` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No budgets yet | `app/dime/Views/BudgetView.swift:56` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Edit Budget | `app/dime/Views/BudgetView.swift:579` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Delete Budget | `app/dime/Views/BudgetView.swift:584` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Overall budget | `app/dime/Views/BudgetView.swift:591` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Hide Suggestions | `app/dime/Views/CategoryView.swift:1345` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Show Suggestions | `app/dime/Views/CategoryView.swift:1345` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Colour | `app/dime/Views/CategoryView.swift:1468` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Add Category | `app/dime/Views/CategoryView.swift:593` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Save Category | `app/dime/Views/CategoryView.swift:930` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Add New Transaction | `app/dime/Views/CustomTabBar.swift:105`<br>`app/dime/Views/HomeView.swift:151` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| \(image) tab | `app/dime/Views/CustomTabBar.swift:256` | Missing key | all 28 locales | Add `%@ tab` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Log | `app/dime/Views/CustomTabBar.swift:38` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Image Saved | `app/dime/Views/HomeView.swift:262` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Check it out in Photos | `app/dime/Views/HomeView.swift:262` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Please re-enable Face ID access in the Settings app to unlock application. | `app/dime/Views/HomeView.swift:352` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Couldn't Open File | `app/dime/Views/ImportDataView.swift:111`<br>`app/dime/Views/ImportDataView.swift:849` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| \(date.formatted(.dateTime.day().month(.wide).year())) (\(format)) | `app/dime/Views/ImportDataView.swift:1216` | Missing key | all 28 locales | Add `%@ (%@)` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Step \(current)/\(total) | `app/dime/Views/ImportDataView.swift:1289` | Missing key | all 28 locales | Add `Step %lld/%lld` (`current` and `total` are Ints) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Step \(current) of \(total) | `app/dime/Views/ImportDataView.swift:1296` | Missing key | all 28 locales | Add `Step %lld of %lld` (`current` and `total` are Ints) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Choose CSV File | `app/dime/Views/ImportDataView.swift:162` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Get a Sample File | `app/dime/Views/ImportDataView.swift:166` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Import 1 Transaction | `app/dime/Views/ImportDataView.swift:190` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Import \(count) Transactions | `app/dime/Views/ImportDataView.swift:190` | Missing key | all 28 locales | Add `Import %lld Transactions` (`count` is an Int) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Import Transactions | `app/dime/Views/ImportDataView.swift:225` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Bring in your history from a spreadsheet or another app. Dime reads CSV files and works out the columns for you. | `app/dime/Views/ImportDataView.swift:225` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Date | `app/dime/Views/ImportDataView.swift:228`<br>`app/dime/Views/TransactionView.swift:1103` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Any common format, with or without a time. | `app/dime/Views/ImportDataView.swift:228` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Currency symbols, separators and negative amounts are fine. | `app/dime/Views/ImportDataView.swift:229` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Matched to your categories, or created for you. | `app/dime/Views/ImportDataView.swift:230` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Optional. | `app/dime/Views/ImportDataView.swift:231` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Match Columns | `app/dime/Views/ImportDataView.swift:250` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Dime matched the columns in \(fileName). Tap a column to change it. | `app/dime/Views/ImportDataView.swift:250` | Missing key | all 28 locales | Add `Dime matched the columns in %@. Tap a column to change it.` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Required | `app/dime/Views/ImportDataView.swift:297` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Optional | `app/dime/Views/ImportDataView.swift:297` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| None | `app/dime/Views/ImportDataView.swift:308`<br>`app/dime/Views/ImportDataView.swift:1395`<br>`app/dime/Views/Settings/SettingsView.swift:150` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Choose | `app/dime/Views/ImportDataView.swift:320` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Date Format | `app/dime/Views/ImportDataView.swift:331` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Reads as \(reading.formatted(.dateTime.day().month(.abbreviated).year())) | `app/dime/Views/ImportDataView.swift:337` | Missing key | all 28 locales | Add `Reads as %@` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Dime can't read \(sample) | `app/dime/Views/ImportDataView.swift:342` | Missing key | all 28 locales | Add `Dime can't read %@` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Custom Format | `app/dime/Views/ImportDataView.swift:371` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| e.g. dd/MM/yyyy HH:mm | `app/dime/Views/ImportDataView.swift:382` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Use d for day, M for month, y for year, H for hour and m for minute, with the same separators as the file. | `app/dime/Views/ImportDataView.swift:397` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Link Categories | `app/dime/Views/ImportDataView.swift:412` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Each category in your file is linked to one in Dime. Anything new is created for you, and you can edit it later. | `app/dime/Views/ImportDataView.swift:412` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Review Import | `app/dime/Views/ImportDataView.swift:690` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Here's what will be added to Dime. | `app/dime/Views/ImportDataView.swift:690` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Transactions | `app/dime/Views/ImportDataView.swift:693` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Dates | `app/dime/Views/ImportDataView.swift:697` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| New Categories | `app/dime/Views/ImportDataView.swift:705` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Skip Duplicates | `app/dime/Views/ImportDataView.swift:725` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| 1 transaction is already in Dime | `app/dime/Views/ImportDataView.swift:729` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| \(duplicateRows.count) transactions are already in Dime | `app/dime/Views/ImportDataView.swift:729` | Missing key | all 28 locales | Add `%lld transactions are already in Dime` (`duplicateRows.count` is an Int) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| 1 row \(NSLocalizedString(reason.description, comment: "")) will be skipped. | `app/dime/Views/ImportDataView.swift:744` | Missing key | all 28 locales | Add `1 row %@ will be skipped.` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| \(count) rows \(NSLocalizedString(reason.description, comment: "")) will be skipped. | `app/dime/Views/ImportDataView.swift:744` | Missing key | all 28 locales | Add `%lld rows %@ will be skipped.` (`count` is an Int; the reason is an already-localized string) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Importing | `app/dime/Views/ImportDataView.swift:767` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Import Complete | `app/dime/Views/ImportDataView.swift:778` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| 1 transaction was added to Dime. | `app/dime/Views/ImportDataView.swift:782` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| \(importedCount) transactions were added to Dime. | `app/dime/Views/ImportDataView.swift:782` | Missing key | all 28 locales | Add `%lld transactions were added to Dime.` (`importedCount` is an Int) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Couldn't Read File | `app/dime/Views/ImportDataView.swift:855` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No Transactions Found | `app/dime/Views/ImportDataView.swift:860` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Choose a %@ Column | `app/dime/Views/ImportDataView.swift:914` | Missing key | all 28 locales | Add `Choose a %@ Column` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| No insights yet | `app/dime/Views/InsightsView.swift:132` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No income this period | `app/dime/Views/InsightsView.swift:1439` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| You kept \(Text("\(percent)%").foregroundColor(Color.IncomeGreen).fontWeight(.semibold)) of income | `app/dime/Views/InsightsView.swift:1445` | Not localizable | all 28 locales | The percent is a nested `Text`, so this is not one catalog key. One format string, and style the number separately. |
| You spent \(Text("\(percent)% more").foregroundColor(Color.AlertRed).fontWeight(.semibold)) than you earned | `app/dime/Views/InsightsView.swift:1447` | Not localizable | all 28 locales | The percent is a nested `Text`, so this is not one catalog key. One format string, and style the number separately. |
| up \(abs(percent)) percent | `app/dime/Views/InsightsView.swift:1467` | Missing key | all 28 locales | Add `up %lld percent` (`percent` is an Int) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| down \(abs(percent)) percent | `app/dime/Views/InsightsView.swift:1467` | Missing key | all 28 locales | Add `down %lld percent` (`percent` is an Int) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Average | `app/dime/Views/InsightsView.swift:1998` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Largest Expenses | `app/dime/Views/InsightsView.swift:2248` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Cash flow | `app/dime/Views/InsightsView.swift:2250` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| your monthly average | `app/dime/Views/InsightsView.swift:2294` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| your daily average | `app/dime/Views/InsightsView.swift:2294` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No recurring transactions | `app/dime/Views/InsightsView.swift:2466` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No logs this week | `app/dime/Views/InsightsView.swift:2605` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No logs this month | `app/dime/Views/InsightsView.swift:2605` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No logs this year | `app/dime/Views/InsightsView.swift:2605` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| vs last week | `app/dime/Views/InsightsView.swift:477` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| vs last month | `app/dime/Views/InsightsView.swift:479` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| vs last year | `app/dime/Views/InsightsView.swift:481` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Every \(interval) days | `app/dime/Views/InsightsView.swift:865` | Missing key | all 28 locales | Add `Every %lld days` (`interval` is an Int) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Every \(interval) weeks | `app/dime/Views/InsightsView.swift:867` | Missing key | all 28 locales | Add `Every %lld weeks` (`interval` is an Int) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Every \(interval) months | `app/dime/Views/InsightsView.swift:871` | Missing key | all 28 locales | Add `Every %lld months` (`interval` is an Int) and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| \(currencySymbol)\(String(format: "%.2f", filtered.string)) was spent \(dateConverterAccessibilityLabel(date: day.id ?? Date.now)) | `app/dime/Views/LogView.swift:1053` | Not localizable | all 28 locales | The amount uses `String(format: "%.2f")`, which ignores the locale decimal separator. Format with `NumberFormatter`, then one catalog sentence. |
| Save as Photo | `app/dime/Views/LogView.swift:1075` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No upcoming logs | `app/dime/Views/LogView.swift:1244` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Stop Recurring | `app/dime/Views/LogView.swift:1482` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Stop Recurring? | `app/dime/Views/LogView.swift:1756` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. The other branch on this line, `Delete '%@'?`, is already in the catalog. |
| \(transaction.displayTitle), \(accessibilityAmount), Transaction Category: \(transaction.wrappedCategoryName), Transaction made at \(timeConverterAccessibilityLabel(date: transaction.wrappedDate)) | `app/dime/Views/LogView.swift:1507` | Missing key | all 28 locales | Add `%@, %@, Transaction Category: %@, Transaction made at %@` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| The transaction will no longer be automatically logged. | `app/dime/Views/LogView.swift:1757` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Confirm | `app/dime/Views/LogView.swift:1759` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No recurring logs | `app/dime/Views/LogView.swift:1803` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No expense logs | `app/dime/Views/LogView.swift:1831` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No income logs | `app/dime/Views/LogView.swift:1832` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No transfer logs | `app/dime/Views/LogView.swift:1833` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No logs in this category | `app/dime/Views/LogView.swift:1874` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No logs on this day | `app/dime/Views/LogView.swift:2027` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Category filter | `app/dime/Views/LogView.swift:2124` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| showing transactions on \(dateString(date)) | `app/dime/Views/LogView.swift:2173` | Not localizable | all 28 locales | Passed as a `String` to `accessibilityTitle`, so this interpolation is not looked up. One format string with that one date as `%@`. |
| showing transactions from … to … | `app/dime/Views/LogView.swift:2238` | Not localizable | all 28 locales | Built with `+` in `LogView.swift` `accessibilityDateString`: “showing transactions from ” + date + “ to ” + date. One accessibility format string with the two dates as `%@`. |
| Close search | `app/dime/Views/LogView.swift:225` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Filter | `app/dime/Views/LogView.swift:225` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| showing transactions in \(dateString(showingDate)) | `app/dime/Views/LogView.swift:2309` | Not localizable | all 28 locales | Passed as a `String` to `accessibilityTitle`, so this interpolation is not looked up. One format string with that one month as `%@`. |
| Clear search | `app/dime/Views/LogView.swift:292` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| No results for “\(searchQuery)” | `app/dime/Views/LogView.swift:780` | Missing key | all 28 locales | Add `No results for “%@”` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| No logs yet | `app/dime/Views/LogView.swift:83` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Clear Amount | `app/dime/Views/NewBudgetView.swift:1231` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Start Date | `app/dime/Views/NewBudgetView.swift:1600` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Create Budget | `app/dime/Views/NewBudgetView.swift:238` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Spend at most … on … from … every … starting … with … | `app/dime/Views/NewBudgetView.swift:322` | Not localizable | all 28 locales | Each chip (`Spend at most`, `on`, `from`, `every`, `starting`, `with`) is already a catalog key. The order cannot change. One sentence key, or leave the limit documented. |
| Starting | `app/dime/Views/NewBudgetView.swift:508` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| the %@ | `app/dime/Views/NewBudgetView.swift:635` | Missing key | all 28 locales | Add `the %@` and translate all 28 locales. The call already goes through `Text`, `String(localized:)`, `NSLocalizedString`, or `LocalizedStringKey`. |
| Designed by the brilliant @rudra_dsigns, check out his work on Twitter. | `app/dime/Views/Settings/Settings Subviews/SettingsAppIconView.swift:26` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Dime definitely isn't becoming one but it never hurts to keep dreaming. | `app/dime/Views/Settings/Settings Subviews/SettingsAppIconView.swift:29` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| An early prototype also designed by @rudra_dsigns that I kinda fancy. | `app/dime/Views/Settings/Settings Subviews/SettingsAppIconView.swift:32` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Haphazardly put together in under 30 minutes, the original Dime icon. | `app/dime/Views/Settings/Settings Subviews/SettingsAppIconView.swift:35` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Allo is by Josh Puckett, Atkinson Hyperlegible Next by the Braille Institute, Fraunces by Undercase Type and Geist Pixel by Vercel, all licensed under the SIL Open Font License. | `app/dime/Views/Settings/Settings Subviews/SettingsAppearanceView.swift:113` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Show Note Suggestions | `app/dime/Views/Settings/Settings Subviews/SettingsFeatureLabView.swift:64` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Displays transaction suggestions whilst you type in the 'Note' field of the new transaction page. | `app/dime/Views/Settings/Settings Subviews/SettingsFeatureLabView.swift:67` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| The 'Excessive' mode makes the entire numpad haptic. | `app/dime/Views/Settings/Settings Subviews/SettingsHapticsView.swift:66` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Haptic Feedback | `app/dime/Views/Settings/Settings Subviews/SettingsHapticsView.swift:68` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Custom notification time | `app/dime/Views/Settings/Settings Subviews/SettingsNotificationView.swift:119` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Display on Log Page | `app/dime/Views/Settings/Settings Subviews/SettingsUpcomingView.swift:24` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Limit to 14-Day Outlook | `app/dime/Views/Settings/Settings Subviews/SettingsUpcomingView.swift:44` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Don't worry, even if you do hide them there, you will aways be able to find all upcoming transactions right here. | `app/dime/Views/Settings/Settings Subviews/SettingsUpcomingView.swift:57` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Start of Month | `app/dime/Views/Settings/Settings Subviews/SettingsWeekStartView.swift:65` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Subtle | `app/dime/Views/Settings/SettingsView.swift:152` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Excessive | `app/dime/Views/Settings/SettingsView.swift:154` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Import Data | `app/dime/Views/Settings/SettingsView.swift:425` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Haptics | `app/dime/Views/Settings/SettingsView.swift:451` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Feature Request | `app/dime/Views/Settings/SettingsView.swift:475` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Follow Dime on X | `app/dime/Views/Settings/SettingsView.swift:498` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Follow Rafael on X | `app/dime/Views/Settings/SettingsView.swift:508` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| What's New | `app/dime/Views/Settings/SettingsView.swift:532` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| transaction recurs daily, button to edit recurring duration | `app/dime/Views/TransactionView.swift:175` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| transaction recurs weekly, button to edit recurring duration | `app/dime/Views/TransactionView.swift:177` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| transaction recurs monthly, button to edit recurring duration | `app/dime/Views/TransactionView.swift:179` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| button to make transaction recurring | `app/dime/Views/TransactionView.swift:181` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Date & Time | `app/dime/Views/TransactionView.swift:2038` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| delete transaction | `app/dime/Views/TransactionView.swift:366`<br>`app/dime/Views/TransactionView.swift:1535` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Dinner, split 3 ways | `app/dime/Views/TransactionView.swift:661` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| What's New in Dime | `app/dime/Views/UpdateSheet.swift:144` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| A Fresh Look | `app/dime/Views/UpdateSheet.swift:35` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Every screen has been rebuilt around Liquid Glass, with cleaner layouts throughout. | `app/dime/Views/UpdateSheet.swift:35` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Daily Backups | `app/dime/Views/UpdateSheet.swift:36` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Dime backs up your data on this device every day, and offers to restore anything that goes missing. | `app/dime/Views/UpdateSheet.swift:36` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Sturdier iCloud Sync | `app/dime/Views/UpdateSheet.swift:37` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Fixes for missing and duplicated transactions, and a sync status in Settings. | `app/dime/Views/UpdateSheet.swift:37` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Redesigned Budgets | `app/dime/Views/UpdateSheet.swift:38` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| New tiles show your pace at a glance, and budgets are set up in a single sentence. | `app/dime/Views/UpdateSheet.swift:38` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Richer Insights | `app/dime/Views/UpdateSheet.swift:39` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| New cards, a category ring, and detailed cash flow and recurring breakdowns. | `app/dime/Views/UpdateSheet.swift:39` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Scrub Through Time | `app/dime/Views/UpdateSheet.swift:40` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Hold and drag a date slider to move quickly between days, weeks and months. | `app/dime/Views/UpdateSheet.swift:40` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Pull to Search | `app/dime/Views/UpdateSheet.swift:41` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Pull down on the log to search, now with dates in your results. | `app/dime/Views/UpdateSheet.swift:41` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Refreshed Widgets | `app/dime/Views/UpdateSheet.swift:42` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Home and Lock Screen widgets match the new design. | `app/dime/Views/UpdateSheet.swift:42` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Easier Imports | `app/dime/Views/UpdateSheet.swift:43` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Bring in CSV files from other apps, with columns, dates and categories matched for you. | `app/dime/Views/UpdateSheet.swift:43` | Missing key | all 28 locales | Add this key to `Localizable.strings` and translate all 28 locales. The call already goes through a localizing API, so the English string is the lookup key. |
| Dime couldn't open my data (\(failure.domain) \(failure.code)) | `app/dime/dimeApp.swift:128` | Not localizable | all 28 locales | Mail subject built in code. `String(localized:)` with the domain and code as `%@`. |

A few calls already hit the catalog and are not listed. Shortcut phrases use App Intents' `${}` placeholders (`Log a new transaction in ${applicationName}`, `Calculate leftover amount for the ${budget} ${type}`, and the rest). Plural and format keys that the call already forms are also in the catalog, including `%lld transactions`, `%lld excluded`, `%lld days` / `weeks` / `months`, `%lld% of spending`, and the backup alert `Backup from %@: %lld transactions…`. `Delete '%@'?` is in the catalog. `Stop Recurring?` is not, and it is in the table.

Suggested category names (`Food`, `Rent`, `Paycheck`, and the rest in `PowerCategory.swift`) are catalog keys. The suggestion row looks them up with `LocalizedStringKey`, and saving a suggestion stores `NSLocalizedString` of that name.

What's New 3.0.1 and 3.1.1 titles are in the catalog and are looked up with `LocalizedStringKey` (`notes.json` for 3.1.1, the list in `UpdateSheet.swift` for 3.0.1). The 3.0 list in that file is not in the catalog. That is the block from `A Fresh Look` through `Easier Imports`. The sheet title `What's New in Dime` and the Settings row `What's New` are missing too.

The budget sentence in `NewBudgetView.swift` (around line 322) is the row `Spend at most …`. Each chip is already a key (`Spend at most`, `on`, `from`, `every`, `starting`, `with`). Several locales store the period as a genitive (`der Woche`, `de la semana`). One `every` cannot agree with all of those.

The “Spent … of …” lines are `String(localized:)` in `BudgetModel.swift`. The lookup keys would be `Spent %@ of %@ in %@` and `Spent %@ of %@ · resets %@`. Those keys are absent, so every language gets the English default. Adding the keys is enough. The widget titles that glue `Earned` / `Spent` to `this week` are the other kind: two translated pieces joined in English order.

## Dates and numbers built by hand

Month and weekday names from `DateFormatter` follow the locale. A fixed `dateFormat` does not follow the locale's order, so `d MMM` is day-then-month for everyone, including US English. `setLocalizedDateFormatFromTemplate` or `Date.FormatStyle` picks the order. Machine formats stay fixed: CSV export `yyyy-MM-dd HH:mm:ss Z` in `ExportPeriodSheet.swift`, receipt parsing `yyyy-MM-dd`, and the export file name.

| Pattern | Where it is shown | Fix |
| --- | --- | --- |
| `d MMM` | `TransactionView.swift` date chip, `SingleTransactionPhotoView.swift` (uppercased), `InsightsView.swift` chart labels and log rows, `LogView.swift` week range, `BudgetModel.swift` period name | Template `dMMM` |
| `E, d MMM` | `TransactionView.swift` | Template `EdMMM` |
| `EEE`, `EEE d MMM`, `MMMM yyyy`, `MMM`, `yyyy`, `EEEEE`, `MMMMM`, `d` | `InsightsView.swift` axis and bucket labels. Widgets use `EEEEE`, `d`, `MMMMM`, `MMM`, and `yyyy` in `InsightsWidget.swift` and `RecentTransactionsWidget.swift` | A single field (`MMM`, `yyyy`, `EEE`) is already a locale name. Combined patterns should use a template |
| `EEEE` | `BudgetModel.swift` reset weekday | Already the locale's weekday name |
| `the %@` plus a `NumberFormatter` ordinal | `NewBudgetView.swift:635` | The ordinal (`1st`, `2nd`, and the locale's forms) is localized. The wrapper `the %@` is not in the catalog. Add that key |
| `%.2f`, and a hardcoded `.` while typing | `NewBudgetView.swift` `typedAmount`, `LogView.swift` accessibility amounts | `NumberFormatter`, so the decimal separator is local |
| `%.0fk` / `%.1fk` | `InsightsStyle.swift:42` `compact` | The `k` and the dot are English. A compact number style lets other locales use 万, mil, and their own separators |
| `%.1f×` | `InsightsView.swift:2294` | In the string table. Keep the multiplication sign. Do not force the digits through a dot |
| A percent sign glued on | Widget rings and the Insights percentages in the string table | A `%lld%%` key lets a locale put a space before `%` or move the sign. `%lld% of spending` is already a key. A bare `%lld%` is not |

## App Store locales

App Store Connect localizes metadata in **50** locales. The codes are Apple's locale-shortcode table in [Managing metadata in your app by using locale shortcodes](https://developer.apple.com/documentation/appstoreconnectapi/managing-metadata-in-your-app-by-using-locale-shortcodes), and the names are the [App Store localizations](https://developer.apple.com/help/app-store-connect/reference/app-information/app-store-localizations) list. Eleven were added on 31 March 2026: Bangla, Gujarati, Kannada, Malayalam, Marathi, Odia, Punjabi, Slovenian, Tamil, Telugu, and Urdu. Ten of those eleven already have repo metadata. Slovenian does not.

`fastlane/metadata/` has **31** storefronts. `scripts/appstore-screenshots/locales.sh` and `captions.json` have **29**. es-MX and fr-CA are in metadata and reuse the es-ES and fr-FR screenshots, which `locales.sh` documents. The in-app languages are the 29 `knownRegions` besides Base.

**19 App Store locales have no repo metadata:**

ar-SA, ca, cs, da, el, en-AU, en-CA, en-US, fi, he, hr, hu, no, pl, pt-PT, ro, sk, sl-SI, sv.

en-US and pt-PT exist in App Store Connect and have no folder under `fastlane/metadata/`. The repo's only English storefront is en-GB.

| App Store locale | Language | Metadata | Screenshots | In-app language | Notes |
| --- | --- | --- | --- | --- | --- |
| `ar-SA` | Arabic | No | No | `ar` | No in-app language. RTL. Arabic script. SF Pro covers it. Allo, Atkinson Hyperlegible, Fraunces, and Geist Pixel do not, so those choices fall back per glyph. Mirror the layout. Do not reuse left-to-right screenshots. |
| `bn-BD` | Bangla | Yes | Yes | `bn` | Shipping. One of the eleven languages added in March 2026. |
| `ca` | Catalan | No | No | `ca` | No in-app language. Latin, left to right. Not a copy of Spanish. |
| `cs` | Czech | No | No | `cs` | No in-app language. Latin, left to right. |
| `da` | Danish | No | No | `da` | No in-app language. Latin, left to right. |
| `de-DE` | German | Yes | Yes | `de` | Shipping. |
| `el` | Greek | No | No | `el` | No in-app language. Greek script, left to right. SF Pro covers Greek. The custom fonts likely do not. |
| `en-AU` | English (Australia) | No | No | `en` | In-app English covers the app. The storefront still needs its own metadata if it should not fall through to the primary localization. |
| `en-CA` | English (Canada) | No | No | `en` | Same as en-AU. In-app language `en`. |
| `en-GB` | English (U.K.) | Yes | Yes | `en` | The only English storefront in the repo. Screenshots are captured as `en` with USD (`locales.sh`). |
| `en-US` | English (U.S.) | No | No | `en` | In App Store Connect, with no `fastlane/metadata/en-US`. In-app language `en`. The US storefront defaults to en-US, so this folder is what stops it falling through to the primary localization. |
| `es-ES` | Spanish (Spain) | Yes | Yes | `es` | Shipping. |
| `es-MX` | Spanish (Mexico) | Yes | Reuses es-ES | `es` | Metadata is present. Screenshots are the Spain set, on purpose. |
| `fi` | Finnish | No | No | `fi` | No in-app language. Latin, left to right. |
| `fr-CA` | French (Canada) | Yes | Reuses fr-FR | `fr` | Metadata is present. Screenshots are the France set, on purpose. |
| `fr-FR` | French | Yes | Yes | `fr` | Shipping. |
| `gu-IN` | Gujarati | Yes | Yes | `gu` | Shipping. Added March 2026. |
| `he` | Hebrew | No | No | `he` | No in-app language. RTL. Hebrew script. Same custom-font fallback as Arabic. Mirror the layout. |
| `hi` | Hindi | Yes | Yes | `hi` | Shipping. |
| `hr` | Croatian | No | No | `hr` | No in-app language. Latin, left to right. |
| `hu` | Hungarian | No | No | `hu` | No in-app language. Latin, left to right. |
| `id` | Indonesian | Yes | Yes | `id` | Shipping. |
| `it` | Italian | Yes | Yes | `it` | Shipping. |
| `ja` | Japanese | Yes | Yes | `ja` | Shipping. |
| `kn-IN` | Kannada | Yes | Yes | `kn` | Shipping. Added March 2026. |
| `ko` | Korean | Yes | Yes | `ko` | Shipping. |
| `ml-IN` | Malayalam | Yes | Yes | `ml` | Shipping. Added March 2026. |
| `mr-IN` | Marathi | Yes | Yes | `mr` | Shipping. Added March 2026. |
| `ms` | Malay | Yes | Yes | `ms` | Shipping. |
| `nl-NL` | Dutch | Yes | Yes | `nl` | Shipping. |
| `no` | Norwegian | No | No | `nb` | No in-app language. App Store Connect's code is `no`, not `nb` or `nn`. An iOS lproj for Bokmål is `nb`. Latin, left to right. |
| `or-IN` | Odia | Yes | Yes | `or` | Shipping. Added March 2026. Apple's API table calls it Oriya. |
| `pa-IN` | Punjabi | Yes | Yes | `pa` | Shipping. Gurmukhi, left to right. |
| `pl` | Polish | No | No | `pl` | No in-app language. Latin, left to right. |
| `pt-BR` | Portuguese (Brazil) | Yes | Yes | `pt-BR` | Shipping. This is not European Portuguese. |
| `pt-PT` | Portuguese (Portugal) | No | No | `pt-PT` | In App Store Connect, with no metadata folder and no in-app language. Do not copy pt-BR. |
| `ro` | Romanian | No | No | `ro` | No in-app language. Latin, left to right. |
| `ru` | Russian | Yes | Yes | `ru` | Shipping. |
| `sk` | Slovak | No | No | `sk` | No in-app language. Latin, left to right. |
| `sl-SI` | Slovenian | No | No | `sl` | Added March 2026, and the only one of those eleven languages with no metadata and no in-app language. Apple's Help page spells it Slovenia. Latin, left to right. |
| `sv` | Swedish | No | No | `sv` | No in-app language. Latin, left to right. |
| `ta-IN` | Tamil | Yes | Yes | `ta` | Shipping. Added March 2026. |
| `te-IN` | Telugu | Yes | Yes | `te` | Shipping. Added March 2026. |
| `th` | Thai | Yes | Yes | `th` | Shipping. |
| `tr` | Turkish | Yes | Yes | `tr` | Shipping. |
| `uk` | Ukrainian | Yes | Yes | `uk` | Shipping. |
| `ur-PK` | Urdu | Yes | Yes | `ur` | Shipping, and the app's only RTL language today. Arabic script. The same custom-font fallback as Arabic and Hebrew applies if the user picks Allo, Fraunces, Geist Pixel, or Atkinson. Added March 2026. |
| `vi` | Vietnamese | Yes | Yes | `vi` | Shipping. |
| `zh-Hans` | Chinese (Simplified) | Yes | Yes | `zh-Hans` | Shipping. |
| `zh-Hant` | Chinese (Traditional) | Yes | Yes | `zh-Hant` | Shipping. |

Arabic (`ar-SA`) and Hebrew (`he`) are the new RTL locales. Urdu (`ur-PK`) is already in the app and already RTL, so it is the layout to test against. Punjabi is Gurmukhi and stays left to right. Default SF Pro and SF Pro Rounded cover Arabic, Hebrew, and Greek. The four custom fonts do not. A glyph the custom font lacks falls back to the system font for that glyph.

