# Localization audit

Phase 2 for iOS 3.1.3. The gaps from the phase 1 audit are closed.

English is the source: **894** string keys, **19** plural keys, **51** widget-configuration keys, and **3** permission keys. `tools/check_localizations.py` checks every locale for those keys, matching format specifiers, the plural categories that language uses, `knownRegions`, and the Xcode variant groups. It also checks that `android/app/src/main/assets/strings` matches the iOS catalog. The Android JSON and `locales_config.xml` are generated from the iOS files by `android/tools/strings2json.py`.

## Marketing version

`MARKETING_VERSION` is **3.1.3** on dime, ExpenditureWidgetExtension, BudgetIntent, and BudgetIntentUI, Debug and Release. `CURRENT_PROJECT_VERSION` is still 21. The TestFlight workflow chooses the build number when it uploads.

## In-app languages

**45** locales ship (`knownRegions` besides Base). The 16 added for the missing App Store storefronts are `ar`, `ca`, `cs`, `da`, `el`, `fi`, `he`, `hr`, `hu`, `nb`, `pl`, `pt-PT`, `ro`, `sk`, `sl`, and `sv`. App Store Connect Norwegian is `no`; the in-app language is Bokmål (`nb`). en-US, en-AU, and en-CA use the English catalog.

Every locale has the English keys. Nothing in the catalog is empty. Format specifiers match. Russian still has two unused extra keys, `left %@ ago` and `over %@ ago`.

| Language | String keys | Plural keys | Keys missing | Widget keys | Permission keys |
| --- | ---: | ---: | ---: | ---: | ---: |
| ar | 894 | 19 | 0 | 51 | 3 |
| bn | 894 | 19 | 0 | 51 | 3 |
| ca | 894 | 19 | 0 | 51 | 3 |
| cs | 894 | 19 | 0 | 51 | 3 |
| da | 894 | 19 | 0 | 51 | 3 |
| de | 894 | 19 | 0 | 51 | 3 |
| el | 894 | 19 | 0 | 51 | 3 |
| en | 894 | 19 | 0 | 51 | 3 |
| es | 894 | 19 | 0 | 51 | 3 |
| fi | 894 | 19 | 0 | 51 | 3 |
| fr | 894 | 19 | 0 | 51 | 3 |
| gu | 894 | 19 | 0 | 51 | 3 |
| he | 894 | 19 | 0 | 51 | 3 |
| hi | 894 | 19 | 0 | 51 | 3 |
| hr | 894 | 19 | 0 | 51 | 3 |
| hu | 894 | 19 | 0 | 51 | 3 |
| id | 894 | 19 | 0 | 51 | 3 |
| it | 894 | 19 | 0 | 51 | 3 |
| ja | 894 | 19 | 0 | 51 | 3 |
| kn | 894 | 19 | 0 | 51 | 3 |
| ko | 894 | 19 | 0 | 51 | 3 |
| ml | 894 | 19 | 0 | 51 | 3 |
| mr | 894 | 19 | 0 | 51 | 3 |
| ms | 894 | 19 | 0 | 51 | 3 |
| nb | 894 | 19 | 0 | 51 | 3 |
| nl | 894 | 19 | 0 | 51 | 3 |
| or | 894 | 19 | 0 | 51 | 3 |
| pa | 894 | 19 | 0 | 51 | 3 |
| pl | 894 | 19 | 0 | 51 | 3 |
| pt-BR | 894 | 19 | 0 | 51 | 3 |
| pt-PT | 894 | 19 | 0 | 51 | 3 |
| ro | 894 | 19 | 0 | 51 | 3 |
| ru | 896 | 19 | 0 | 51 | 3 |
| sk | 894 | 19 | 0 | 51 | 3 |
| sl | 894 | 19 | 0 | 51 | 3 |
| sv | 894 | 19 | 0 | 51 | 3 |
| ta | 894 | 19 | 0 | 51 | 3 |
| te | 894 | 19 | 0 | 51 | 3 |
| th | 894 | 19 | 0 | 51 | 3 |
| tr | 894 | 19 | 0 | 51 | 3 |
| uk | 894 | 19 | 0 | 51 | 3 |
| ur | 894 | 19 | 0 | 51 | 3 |
| vi | 894 | 19 | 0 | 51 | 3 |
| zh-Hans | 894 | 19 | 0 | 51 | 3 |
| zh-Hant | 894 | 19 | 0 | 51 | 3 |

Plural categories the checker requires:

| Languages | Categories |
| --- | --- |
| ja, ko, zh-Hans, zh-Hant, th, vi, id, ms | other |
| ru, uk, pl, cs, sk | one, few, many, other |
| hr, ro | one, few, other |
| ar | zero, one, two, few, many, other |
| he | one, two, many, other |
| sl | one, two, few, other |
| every other locale | one, other |

## Strings that were hardcoded

The 198 user-facing strings from phase 1 are catalog keys. Sentences that were built by joining translated pieces (`Spent` plus `this week`, budget amounts, import counts, date ranges) are one format string each, with `%@` and `%lld` so a translation can reorder them. Counts use `Localizable.stringsdict`. Dates use `setLocalizedDateFormatFromTemplate` (`dMMM`, `MMMMyyyy`, `EEEdMMM`, `EEEEdMMMM`) instead of a fixed `d MMM` order. Compact amounts use the locale's compact number style. The new-budget sentence is one pattern with `{amount}`, `{category}`, `{accounts}`, `{period}`, `{start}`, and `{rollover}`, so each language can put the tokens in its own order.

French **Off** / **On** are **Désactivé** / **Activé**. French number entry is **Avec virgule** and **Sans les centimes**. Dutch number entry is **Met komma** and **Zonder centen**.

## Right to left

Arabic and Hebrew are the new right-to-left languages. Urdu was already right to left. Back buttons use `chevron.backward` and `chevron.forward`. The budget stepper's drag follows the layout direction. Screenshot composition right-aligns the hero for `ar`, `he`, and `ur`. Custom fonts that lack Arabic or Hebrew glyphs fall back per glyph; SF Pro covers those scripts.

## App Store locales

`fastlane/metadata/` now has the 19 storefronts that were missing: `ar-SA`, `ca`, `cs`, `da`, `el`, `en-AU`, `en-CA`, `en-US`, `fi`, `he`, `hr`, `hu`, `no`, `pl`, `pt-PT`, `ro`, `sk`, `sl-SI`, and `sv`. Names and subtitles stay within 30 characters, keywords within 100. `marketing_url.txt` and `apple_tv_privacy_policy.txt` are empty, the same as the storefronts that already shipped. Screenshot captions for those locales are in `scripts/appstore-screenshots/locales.sh` and `captions.json`. Screenshots are captured on a Mac after merge; this change does not capture them.

No App Store locale is missing metadata, and no shipping locale is missing catalog keys.
