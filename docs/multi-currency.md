# Multiple currencies

How Dime stores, converts and syncs amounts in more than one currency, and what has to stay true as the
app grows. The top priority is that no data is ever lost.

## Data model

`MainModel 3` adds one attribute to one entity:

| Entity | Attribute | Type | Optional | Default |
| --- | --- | --- | --- | --- |
| `Transaction` | `currencyCode` | String (ISO 4217, upper case) | yes | none |

Nothing else changed: amounts are still `Double`, and `Budget`, `MainBudget`, `TemplateTransaction` and
`Category` are exactly as in `MainModel 2`. The attribute is optional with no default, which is what
CloudKit requires and lets Core Data migrate existing stores lightweight. Before migrating,
`StoreSnapshot` keeps a SQLite copy of the untouched store in `PreMigrationSnapshots`.

`Transaction.currencyCode` is the currency of that transaction's `amount`, and it is authoritative.
Nothing else decides what currency a stored amount is in.

`MainModel 9` adds `Account.currencyCode` (String, ISO 4217, optional, no default): the currency an account's
balance is kept and shown in (see Account currencies below). It labels nothing: an account can hold transactions
in any currency.

## What a missing currency means

`currencyCode == nil` means "the user's main currency": the `currency` value in the app group defaults
(`group.com.rafaelsoh.dime`), which is synced between devices through `NSUbiquitousKeyValueStore`. That is
exactly what every transaction meant before currencies were stored, so migration writes nothing.

`nil` is a legacy value only:

- No automatic process rewrites existing transactions. The only bulk writes are the two choices offered
  when the user changes their main currency (below).
- Every transaction created by this version names its currency: the app, CSV import, the New Transaction
  shortcut, templates and recurring occurrences (which copy their parent's currency, including a legacy
  `nil`). Backups restore whatever the backup holds.
- **Before transactions ever move into a store shared with other people, every `nil` row must be stamped
  with an explicit code**, through the same path as the "Convert" choice: user initiated, backed up first,
  only once the store is current with iCloud, in resumable batches that change nothing but
  `currencyCode`. Participants can have different main currencies, so `nil` would mean different things to
  each of them.

## The one place a new transaction's currency is chosen

`CurrencyPreferences.defaultCurrency(mainCurrency:recent:accountCurrency:)`, called through
`DataController.currencyForNewEntry(in:)` for the entry screen. It returns the account's currency when that isn't
the main currency, otherwise the last currency used, and the main currency if none has been. Shortcuts,
automations, imports and anything else nobody watches use `currencyForNewTransaction(in:)`: the account's
currency, which is the main currency for Main and for an account without one.

## Conversion

- Conversion happens when amounts are read, always into the *viewer's* main currency. Converted amounts and
  rates are never written to Core Data or CloudKit, and nothing per viewer is synced.
- Every total goes through `CurrencyConverter`. Amounts with no currency or in the main currency are added
  exactly as before, in the same order, so the totals are bit-for-bit what they were
  (`MoneySummingEquivalenceTests`).
- An amount whose rate isn't known is never treated as 1:1. It is left out of the total and counted in the
  total's `ConversionReport`, and the UI says so: "≈ $1,240 · 2 excluded".
- Budgets stay in the main currency. Spending against a budget is the converted sum of its transactions.
- Spending and income (flows) always convert each transaction at the rate on its own date. Balances (stocks) are
  different: see Account currencies.
- Nothing in the conversion, totals, backups, CSV or currency picker code assumes a transaction has a
  category.

## Exchange rates

`ExchangeRateStore` keeps daily rates as JSON in the app group container
(`ExchangeRates/rates.json`), so the widgets and intents can read them. Only the app fetches.

- One pivot: every rate is "units per US dollar", and a cross rate is `r[B] / r[A]`.
- Each transaction converts at the rate on its own date. Lookup order: that date, then the nearest earlier
  cached date that has the currency, then the latest rates. Otherwise the amount is unconvertible.
- Providers, free and keyless:
  - [fawazahmed0/exchange-api](https://github.com/fawazahmed0/exchange-api): `latest` or a date tag without
    zero padding (`2025.3.1`) on jsDelivr, with the `currency-api.pages.dev` mirror as a fallback. Over 200
    currencies, history from 2 March 2024.
  - [Frankfurter](https://frankfurter.dev) (European Central Bank): about 30 currencies back to 1999, used
    for dates before March 2024 (a year per request) and when exchange-api fails.
- Historical days are cached forever; the latest rates are refreshed at most once a day, or from Settings ›
  Exchange Rates. Only days that have foreign-currency transactions are fetched, up to 40 requests per
  refresh with a short pause between them. Without foreign transactions nothing is fetched at all.
- A cache file that can't be read is deleted and rebuilt. It never crashes the app.

## Account currencies

An account's balance is kept in its own currency; what it's worth in the main currency is that balance at the
latest rate.

- Main is always in the main currency. An account whose `currencyCode` is nil is in the main currency too,
  whatever that is, which is what every account before `MainModel 9` meant. Migrating writes nothing.
- `Account.currency(mainCurrency:)` resolves it; `Account.ledgerConverter(from:)` converts into it.
  `CurrencyConverter.converting(into:)` keeps reading amounts without a currency as the main currency
  (`unlabelledCurrency`).
- An account's balance, starting balance, goal target, debt payment and debt interest are all in the account's
  currency. A transaction in another currency counts at the rate on its own date, when the money moved. There is
  no stored "settled amount": to record exactly what a card was charged, log it in the card's currency.
- Totals across accounts, such as the net worth in the log's Balances mode, take each account's balance at the
  latest rate (`CurrencyConverter.heldAmount`, `Sequence.heldTotal`). A balance is worth what it is worth today,
  not the sum of old conversions, so a euro account's dollar value moves with the rate. Offline it uses the last
  rates downloaded; a currency never downloaded leaves the account out and counts it, never 1:1.
- With every account in the main currency (`AccountCurrencies` empty) totals take exactly the old path, bit for
  bit.
- Rates: the latest rates are kept fresh whenever an account isn't in the main currency, and the days of
  transactions in such an account that aren't in its currency are fetched like foreign transactions' days.

Where it shows:

- The account, goal and debt editors have a currency button next to the name (not for Main). When there are
  amounts the account keeps for itself (starting balance, target, payment) and a rate between the two
  currencies, picking another currency asks whether to convert them at the latest rate or keep the same
  numbers. The goal and debt editor converts the amounts in its sentence as you watch. Without a rate they keep
  their numbers.
- Account balances, the account picker, goal and debt tiles and details, the savings widget, Shortcuts and
  reminders show an account's amounts in its currency. Insights is in the main currency across every
  account, and entirely in an account's currency when that account is selected (`InsightsAccountFilter.converter`),
  so it never mixes two.
- A new entry defaults to its account's currency when that isn't the main currency, until the currency is picked
  by hand. Picking the account's currency automatically isn't remembered as the last used one.
- Transfers keep one currency on both legs, the one they were sent in. The receiving account counts the
  incoming leg at that day's rate, and the entry screen previews it ("≈") in the receiving account's currency.
- The watch enters amounts in the account's currency, and the phone refuses a watch entry in any currency other
  than the main one or the account's.
- CSV rows without a currency take their account's currency.
- Android keeps `currencyCode` on accounts (database version 3) so backups round-trip, but still shows every
  balance in the main currency.

## Changing the main currency

Settings › Primary Currency asks:

- **My transactions were actually in X** (relabel): transactions labelled with the old main currency are
  relabelled X, and those without a currency follow the main currency. This is what changing the currency
  always did.
- **Convert to X**: transactions without a currency are labelled with the old main currency, then the main
  currency becomes X, so they're converted from then on.

Both refuse to start until `DataController.isDataCurrentWithICloud` is true, take a JSON backup through
`BackupManager.backUpNow` and stop if it fails, store the plan in the app group defaults, then change only
`currencyCode` on a background context in batches of 500 with predicate-scoped fetches. Changed rows stop
matching the predicate, so an interrupted change resumes on the next launch (or when the store is current
with iCloud) and changes nothing once it's done. The main currency only switches after every batch is
saved. When no transaction needs changing, the currency switches straight away, as before.

Templates and accounts follow the same plan, in one save each before the transactions. Convert labels accounts
without a currency with the old main currency, so a dollar account doesn't silently become a yen one; relabel
moves accounts labelled with the old currency to the new one with their transactions. Accounts in any other
currency are left alone. Nothing needs changing only when no transaction, template or account does.

## Sync and older versions

- The new attribute syncs as `CD_currencyCode`. **Before releasing, run a Debug build with the
  `-initializeCloudKitSchema` launch argument against the development environment, then deploy the schema
  to production in the CloudKit Dashboard.** A release whose schema isn't deployed fails to export
  transactions that have a currency.
- Older app versions ignore the attribute. They show a foreign amount as if it were in the main currency
  (¥1,200 reads as $1,200 in their totals), but the stored amount and currency are untouched. Their own
  model has no `currencyCode`, so they never write one; NSPersistentCloudKitContainer is expected to leave
  the field alone when such a device edits another attribute of the record. That expectation hasn't been
  verified yet and is part of the manual test plan (edit a foreign transaction on the App Store build, then
  check the currency on the new build).
- Older versions restoring a backup written by this version ignore the currencies in it. This version
  refuses backups from a newer format than it knows rather than dropping their fields.
- `Account.currencyCode` (`MainModel 9`) needs the same schema deployment before release, or accounts with a
  currency fail to export. Versions before it read every account as being in the main currency: a €500 goal's
  target and starting balance show as $500 there. Its transactions still carry their own currencies, and
  nothing stored changes.
- Earlier versions of Dime refuse format 4 backups rather than drop account currencies.
  Android reads format 3, so it needs the same field before an iOS backup from this version restores there.
- The main currency is synced through iCloud key-value storage. If another device has a different main
  currency it adopts this one on launch; transactions stamped or relabelled here reach it through
  CloudKit.

## Backups and CSV

- Backup format version 4 adds `currencyCode` to each account. Restoring gives an account without one the
  backup's main currency, as for transactions. Version 3 and earlier files still restore.
- Backup format version 2 adds `currencyCode` to each transaction. Version 1 files still restore (every
  currency `nil`). Restoring never changes existing objects, and id-less rows from old versions still match
  by date, amount, note and type, without the currency.
- CSV export appends a `Currency` column at the end, so earlier columns keep their positions. Rows without a
  currency are exported with the main currency, and three-digit currencies keep three decimals.
- When the exported period has a row in another currency, CSV export also appends `Primary Amount` and
  `Primary Currency`: each row's unsigned amount in the main currency at the rate on its own date (the rate
  store's usual fallbacks apply), and the main currency's code. A row without a rate leaves `Primary Amount`
  blank, never 0 or the native amount, and the export sheet says how many. An export in the main currency alone
  keeps the seven columns. Both legs of a transfer convert to the same amount.
- CSV import accepts an optional column of ISO codes. Empty cells use the main currency; codes Dime doesn't
  know are skipped and reported, never read as the main currency. Columns headed `Primary Amount` or
  `Primary Currency` are never mapped automatically, wherever they sit, so re-importing an export reads the
  native `Amount` and `Currency`.
- Import reads transfer types in other languages (`Virement sortant`, `Überweisung`, `Transferencia`...). A
  type that names no direction goes by a negative amount; legs without a matching other leg are imported as
  expenses or income, and the review step counts them.

## Showing amounts

Where the symbol goes is the locale's decision, not the currency's: euros are "€12" in English and Irish, "12 €"
in German, French and Spanish, and "€ 12" in Dutch. Never build an amount as `symbol + number`.

- A whole amount: `MoneyFormatter.string` (Android: `Money.format`).
- An amount built from pieces, such as a grey symbol beside the number, a sign, or a number still being typed:
  `CurrencyLayout.of(code)` (Android: `Money.layout`). Its `prefix` and `suffix` hold the symbol and its spacing,
  and one of them is empty. `string(number, sign:)` puts a sign in front of everything ("-$12", "-12 €"), and
  `text(...)` on iOS gives the usual grey-symbol `Text`. `BudgetFormatter` and `InsightsFormatter` carry one.

## Future work to keep in mind

- **Account currencies** in the UI, transfers between accounts in different currencies, and goals, debts,
  Insights, widgets, Watch, CSV and Android following them. The data layer above is in place for all of them.
- **Transactions without categories**: the currency code paths already allow `category == nil`.
- **Sharing** accounts, transactions and budgets through CloudKit sharing: stamp legacy `nil` rows first
  (above). Each participant converts to their own main currency when reading; rates and converted amounts
  stay local. A shared budget's currency would need its own field then, which is a schema change for later.
