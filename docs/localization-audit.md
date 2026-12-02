# Localization audit

English in `app/Localizations/en.lproj` is the source of truth. Coverage is the share of those keys present in each locale. `tools/check_localizations.py` fails the iOS workflow when a locale is missing a key, a format specifier (`%@`, `%lld`, `%d`, including positional forms), or a plural category that the language actually uses for ordinary integers.

## Coverage

### Before (main, 600 English keys, no Ukrainian)

| Locale | Strings | Notes |
| --- | --- | --- |
| en | 600/600 (100%) | `en.json` had 582/600. Eighteen newer keys, mostly iCloud and Apple Intelligence copy, had not been generated for Android. |
| bn, gu, hi, id, kn, ml, mr, ms, or, pa, ta, te, th, ur, vi | 599/600 (99.8%) | Missing the iCloud storage backup error. |
| de, es, fr, it, ja, ko, nl, pt-BR, ru, tr, zh-Hans, zh-Hant | 597/600 (99.5%) | Also missing `with` and `from`. |
| uk | 0/600 (0%) | Not a shipping locale. |

About thirty keys the app already used (`Overall`, `Search`, `Close to limit`, and the budget pace lines) lived in most translations but not in English, so they were not part of the catalog. Widget configuration strings shipped only for en, fr, and ru, and the French and Russian files were still English. There was no `InfoPlist.strings`. Roughly thirty App Intent and shortcut strings were not in the catalog. Android `en.json` lagged the iOS catalog, and several Compose labels bypassed `t()`.

### After Ukrainian (PR A, catalog still 600 keys)

Ukrainian is 600/600 of that catalog, with plural categories one/few/many/other. Every other locale is unchanged. Android `uk.json` matches. `en.json` is still 582/600.

### After this change (696 English keys)

Every shipping locale, including Ukrainian, has 696/696 (100%). Russian keeps two extra keys that are not in English and are not referenced by the app (`left %@ ago`, `over %@ ago`). Android JSON matches the iOS strings and plurals for all 29 locales, and `locales_config.xml` includes `uk`.

Also present for all 29 locales:

- `InfoPlist.strings` for Face ID, camera, and photo library add, wired into the dime target.
- `WidgetConfiguration.strings` (51 keys), in the widget extension target so the configuration UI loads them. French and Russian are translated; `${count}` is unchanged.

## Issues fixed

- Filled the backup-error, `with`, `from`, and `Search` gaps, and brought the previously uncataloged budget and insights keys into English.
- Moved App Intent titles, dialogs, shortcut phrases (`${applicationName}`, `${budget}`, `${type}`, and the rest), and the snippet labels `Net total`, `Earned`, `Spent`, `today`, and `all time` into the catalog. The English text is unchanged.
- Restored `%@` in the French and Russian credit lines. The name and the heart icon are inserted at runtime, so a hardcoded name dropped them.
- French “il y a 1 semaine/mois/an” now uses `%lld`, matching the English one-form.
- Russian `Localizable.stringsdict` had duplicate keys. The later copies replaced translated plurals with English leftovers (`Empty`, `days`) and dropped `other`. The duplicates are gone. The one-forms for days and hours left use `%lld`, so 21 and 31 agree.
- Android budget and insights labels that were hardcoded now go through `t()`: overall, largest expenses, top categories, forecast, no spending, net, percent of spending, of income, recurring, `/month`, `%@/year`, close to limit, nothing spent yet, resets, per-day pace, the budget sentence, and `under`.

## Still needs a native pass

The new strings were written to match each locale’s existing finance terms. They are not a substitute for a native read, especially where a lead word has to sit in front of a token the app cannot reorder.

- Ukrainian: `Показувати копійки` for Display Cents; the budget chips `з`, `та`, `перенесення`, and `тижня`; pace lines that are not in the stringsdict and so cannot change form (`ще %lld дн.`, `%@ на день протягом %lld дн.`).
- Budget sentence. `every`, `on`, `starting`, `from`, and `with` are separate chips. Several locales already store the period as a genitive (`der Woche`, `de la semana`, `дня недели`, `haftanın`). A single `every` cannot agree with all of those. Indic, Turkish, and Japanese leads have the same word-order limit.
- New copy in Hindi, Bengali, Marathi, Telugu, Tamil, Gujarati, Kannada, Malayalam, Punjabi, Odia, Urdu, and Thai: intents, permission text, and widget phrases. Terminology follows the existing catalog; grammar should be read by a native speaker.
- Russian plural one-forms for the unit words (`неделя`, `месяц`) are the dictionary form. The number is drawn beside them.
- Strings that are still English because they were not part of this catalog: the CSV import flow, What’s New, several empty states (`No budgets yet`, `No logs yet`), `Stop Recurring`, the “Spent … of …” budget sentences, and `the 1st`. Confirming each call site is a follow-up, not a behavior change.

`tools/check_localizations.py` does not judge tone. It only checks that every locale has the English keys, the same specifier types, the plural categories for that language (other; plus one; plus few and many for Russian and Ukrainian), a widget table, permission strings, that those files are members of the Xcode project, and that Android JSON matches the iOS strings and plurals.
