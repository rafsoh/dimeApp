# Sentry

Dime reports crashes, app hangs, and a small set of data-integrity events to the Sentry project `dime-ios` in the org `dime-1x` (US region). The goal is to explain reports of all data disappearing after an update, without sending the contents of anyone's books.

## Setup

The app links the official [sentry-cocoa](https://github.com/getsentry/sentry-cocoa) SDK 9.35.0 (the current stable release) through Swift Package Manager. The product is the prebuilt `Sentry` binary, on the `dime` app target only.

`SentryBootstrap.start()` runs at the top of `dimeApp.init`, before `DataController` opens the store. Release builds use the environment `production` and a release name of `bundle-id@version+build`. Debug builds set the environment to `debug` and `enabled = false`, so Xcode runs do not spend the free Developer plan quota. Unit tests do not start the SDK.

Crash reporting and app hang tracking (2 second threshold) are on. Tracing is sampled at `tracesSampleRate = 0.1`. Session replay is off (`sessionSampleRate` and `onErrorSampleRate` are 0), and screenshots and view hierarchies are not attached.

### Extensions

The widget and the intent extensions compile the same store-loading code, but they do not link Sentry. The SDK is a static binary of several megabytes, and each extension would embed its own copy. Those processes instead write a short, privacy-safe record into the app-group defaults. The app forwards that queue the next time it launches. Extension crash stacks are not reported.

## What is sent

- Crash reports, watchdog terminations, and app hangs: stack traces, OS and device model, app version, and the in-memory breadcrumb trail.
- One sampled performance trace in about ten launches (app start and view-controller class names). No Core Data, file, or network spans.
- Data-integrity breadcrumbs and captured events. Values are counts, booleans, file sizes, and short tokens such as `import` or `NSCocoaErrorDomain`. See the list below.
- For app hangs, what the main thread was doing: run loop state and mode, the Core Data operation and entity, the calling file and function, CloudKit events in flight, app state, tab and memory footprint. See [Diagnosing hangs](#diagnosing-hangs).

No Sentry user is set. `sendDefaultPii` is false, and scope persistence is off. `beforeSend` removes the user, the HTTP request, the device name, and identifier-like context fields. `beforeBreadcrumb` drops automatic breadcrumbs other than app, device, and view-controller lifecycle, and it drops those too when the message is not a class or lifecycle name. Their data is removed except `screen`, the view controller's class name, which is kept when it reads as one (letters, `.`, `_`, `<`, `>`, `:`, `-` and spaces), so a crash with no app frames still says which screen was open.

In the Sentry project settings, turn on **Prevent Storing of IP Addresses** (Security & Privacy). The Cocoa SDK has historically left IP inference to the server even when the client sends no PII.

## What is not sent

- Transaction amounts, notes, dates, or currency codes
- Category names, emoji, or colours
- Merchant or payee text, budget names, or any other text the user typed
- Account identifiers, Apple ID, device name, IDFV, or a Sentry user id
- Screenshots, view hierarchies, or session replay
- Core Data predicates, SQL, or the contents of a backup file
- The full store path (it contains the app-container id)

Error objects are reduced to a domain and code chain before they are captured. Crash reasons go through `DataIntegrityLog.redactedExceptionReason` in `beforeSend`: Core Data exception reasons describe the record involved (amount, currency, dates, note), so everything from `data: {` on, `x-coredata://` store ids, and quoted text are removed. CloudKit partial failures often embed the record that failed; that record is not included. Network failures during sync are breadcrumbs only, because an offline device would otherwise create an event on every retry.

## Events that diagnose missing data

These are the captured messages, in addition to ordinary crashes:

| Situation | Message |
| --- | --- |
| Migration finishes with fewer transactions, categories, budgets, or templates than before | Store migration reduced record counts |
| The store opens with zero transactions, though the previous load (in any process) had more than the person has deleted since, at least half of it unexplained, and Erase All wasn't used since that load | Store emptied unexpectedly |
| After iCloud is current, the store plus what the person deleted since the newest backup is under half that backup (and at least 10 were in the backup) | Transaction count is far below the newest backup |
| A CloudKit import or setup ends with that same kind of drop, and it was not a bulk delete in the same moment. The event names the two history authors that deleted the most transactions since the event began, as `deleter1`/`deleter2` with `deleter1Count`/`deleter2Count`. (Until 3.1.3 these were `author1` and `author1Deletes`, which Sentry's scrubber replaced with `[Filtered]` because the key contains "auth".) | CloudKit sync reduced the transaction count |
| CloudKit setup fails and leaves the store out of the coordinator; the app opens it again without iCloud for the rest of the launch | Store reopened without iCloud after CloudKit setup removed it |
| Store load, the pre-migration snapshot, a context save, a backup, a restore, or a CloudKit event fails, other than for the network, with 134400 or 134419, or only because iCloud is full or busy (CKError 25, 6, 7 or 23, alone or inside a partial failure; a full iCloud is reported as "iCloud uploads stalled") | The caught error, domain and code only. Partial CloudKit failures add their per-record codes as `partialCodes`. |
| The store failed to open, then opened on the second attempt a second later | Persistent store loaded on the second attempt |
| A fetch, count, or history read fails, and the screen or widget would have shown nothing | Reading data failed in `<Type.function>` (see below) |
| Changes made on this device haven't reached iCloud: iCloud is full, exports have failed for a day for a reason other than the network, or nothing has been exported for three days | iCloud uploads stalled (`reason` is `quota`, `failing` or `silent`; see "Uploads that don't reach iCloud") |
| A store that isn't mirrored has under half the transactions it had at this launch's load (at least 10 before), less what the person deleted, with no bulk delete since launch. Checked 5 seconds after opening and on every return to the foreground. | Transactions dropped in a store that isn't synced (`trigger` is `afterOpen` or `foreground`) |
| Transactions went missing (any of the drops above), the newest backup doesn't cover them, and an older backup has clearly more | Transactions went missing; offering the fullest backup (`source` is `migration`, `emptied`, `cloudKit` or `local`) |
| A backup written from a pre-migration copy has more than twice the transactions in the store (at least 10), with no bulk delete since the copy | Transaction count is far below the copy kept before an update |
| Transactions went missing and no backup on the device has them. The person is told and asked to contact support rather than delete the app. | Transactions went missing and no backup on this device has them |
| The iCloud account signed in now is not the one the last mirrored launch saw. The store opens without CloudKit, so CloudKit can't remove what it mirrored for the old account. | iCloud account changed since the last launch; sync paused to keep this device's data |
| Opening the store (account check, pre-migration copy, migration, load) took 10 seconds or more | Opening the store took over 10 seconds |
| A pre-migration copy couldn't be turned into a backup (tried again next launch) | Reading a pre-migration copy failed |

Captured events carry these values in the `data_integrity` context. A CloudKit event's kind (setup, import or export) is `eventType` there, because Sentry treats a context's `type` key as the kind of context and showed it as `default`; breadcrumbs keep `type`. Only the first eligible CloudKit sync failure on each device and build becomes an event. Later failures remain breadcrumbs. The event carries the top-level domain and code in the `sync.error` tag and the phase in `sync.operation`. Its fingerprint includes the phase, domain and code, so these events group separately from native crashes. It includes `chain`, the domain and code of each error under it.

On 3.2.2 an iPad that had 160 transactions at its last load, 159 of them deleted by hand since, and none at the next load was reported as emptied and as missing with no backup (DIME-IOS-8A, 8B). The one left over is far likelier a delete on another device or by an import than a wipe, so `Store emptied unexpectedly` now needs at least half of the previous count to be unexplained, and Erase All since the last load (the `erasedSinceLastLoad` flag on `store loaded`; `erasedAll` stays set for good once Erase All was ever used) rules it out.

Breadcrumbs (not their own issues) also cover: no import finished within a minute of launch or of returning to the foreground while online with mirroring on (an event until 3.2; iOS often runs no import when nothing changed, so it came from healthy devices), migration start and the pre-migration snapshot from the store copy kept before migrating (including `pre-migration snapshot made by SQLite after Core Data refused`, when Core Data's copy failed and SQLite's online backup made it instead), store load counts, iCloud sync preference changes, the legacy iCloud setting being carried over, CloudKit event start and finish, CSV import counts, backup written or skipped, restore started and finished, erase-all, and a bulk delete (a category, or 10 or more transactions). The pre-migration count is an integer read from the old store with migration disabled.

An out-of-space backup failure leaves a breadcrumb and a message in Settings › Backups. Automatic attempts can retry after an hour, and Back Up Now can retry immediately.

On the first launch after updating from 2.1.3, which kept no count, `Store emptied unexpectedly` compares with the count read from the old file before migrating it. The `store loaded` breadcrumb carries `firstLoadWithCount` then.

The empty-store and below-backup issues are sent once per app version so a launch loop cannot drain the quota. Counts that can't be read are left out of these checks rather than read as 0; a failed read used to look like every row was gone.

Counting happens on a background context, and only around CloudKit imports and setup. Exports follow every save, and counting on the main thread for each one waited on the store while CloudKit held it.

## Diagnosing hangs

Many app hangs arrive with no app frames, only `main` (DIME-IOS-9, DIME-IOS-A), and most show the main thread asleep in its run loop. That's either the whole process paused by iOS or the main queue waiting behind something not on the stack. `HangWatchdog` (in `SentryBootstrap.swift`, app only) tells these apart. A thread of its own asks the main thread to answer every half second. A run loop observer notes when the main run loop goes to sleep and wakes. `MainThreadActivity` (in `DataIntegrityLog.swift`) notes each fetch, count and save on the main thread, the CloudKit events in flight and the tab on screen. It sends no events of its own.

- `main thread stalled` (breadcrumb, after 1, 4, 10 and 30 seconds without an answer): `waitedMs`; `runLoop` `asleep` or `awake`, `runLoopUnchangedMs` and `runLoopMode` (a system mode name, which shows a nested or modal run loop); `paused`; `operation` (`fetch:Transaction`, `count:Category`, `save`, or `none`), `operationMs` and `site` (the calling file and function, such as `LogView.swift:body`); `cloudKit` (`import`, `export`, `setup`, joined with `+`, or `none`); `appState`; `screen` (the tab); `memoryMB`, the app's footprint.
- `main thread recovered` (breadcrumb): `ms`, `paused`, `operation`.
- `process paused` (breadcrumb): the watchdog's own thread was stopped for `ms`, so iOS paused the process. `mainAnswerPending`, `appState`.

While a stall lasts, and for 10 seconds after it, the scope carries the tags `hang.runloop`, `hang.paused`, `hang.operation`, `hang.cloudkit`, `hang.appstate` and `hang.screen`. `beforeSend` sets them on every app hang event, with the stall in the `main_thread` context, and `hang.watchdog`: `seen`, or `none` when the watchdog noted no stall. A fatal hang is sent at the next launch, so the stall is also kept in the app's own defaults while it lasts and read back then. A fatal hang with `hang.watchdog:none` ended with the process paused or killed before the main thread had been unanswered for a second.

A hang with no app frames besides `main` is grouped by `app-hang-without-app-frames`, its kind (`fatal`, `full`, `partial`), `paused` or the run loop's state, and the operation, rather than all under `dimeApp.$main`.

From 3.2.3, Sentry's own hang tracking is paused while the app is in the background (`SentrySDK.pauseAppHangTracking()` on `didEnterBackground`, resumed on `willEnterForeground` and `didBecomeActive`). iOS suspends a backgrounded app, and a Mac running the iPad app (reported as `iPad8,6`) naps it once its window is hidden. Sentry's detector stops too, counted the time asleep as a blocked main thread, and sent a process ended while suspended as a fatal hang. That was most of DIME-IOS-9 and A and the Mac reports DIME-IOS-86, 87, 88 and 8C. `HangWatchdog` keeps running, and `hang tracking paused` / `hang tracking resumed` breadcrumbs mark the switch.

To find out what a hang was doing, search by these tags: `hang.paused:true` hangs are iOS pausing the process; `hang.runloop:asleep hang.paused:false` is the main queue held up while the main thread waits; `hang.operation:fetch:Transaction` is a main-thread fetch.

## Uploads that don't reach iCloud

Support emails from 2.1.3 showed a pattern: changes stopped reaching iCloud, often because iCloud was full, and nobody knew until the device's copy was wiped and only what iCloud had came back. `UploadBacklog` (in `DataController.swift`) records the oldest change made on this device that no successful export has covered. Changes saved in the app, in Shortcuts and Siri, in widgets and intents (when the app merges them), and by a restore all count. The backlog is kept in the app group, so it lasts across launches. An export clears it only up to the moment that export started.

The person is told with an alert, and Settings › iCloud Sync shows the problem for as long as it lasts:

- iCloud full (CloudKit `quotaExceeded` anywhere in an export's error, or in a setup error): right away
- exports failing for another reason: after 24 hours
- no export failure and no export success: after 72 hours
- offline (a network error was the last failure, and iCloud isn't also full): never

At launch, nothing is shown until this launch has tried an upload or 2 minutes have passed, because CloudKit usually uploads what earlier launches left within seconds. The alert comes back every 7 days while the problem lasts. `iCloud uploads stalled` is captured once per app version for each reason, with `hoursPending`, `quotaExceeded`, and the last failure's domain and code. Nothing is tracked while sync is off or paused because there's no iCloud account.

## Backups

Automatic backups are written when the app goes to the background: after any change to records (made here, by an extension, or by sync), at most once an hour, and otherwise once every 20 hours. The newest backup is then close to what the store held at the end of the last session, which is what a sync wipe at the next launch would remove. The existing guards still apply: an empty store, or one with less than half the newest backup's transactions, doesn't write an automatic backup.

Pruning keeps the 5 newest, the newest of each of the last 14 days and the last 8 weeks that have one, and the backup with the most transactions. Data loss is often noticed weeks later, and frequent backups would otherwise push out every copy from before it.

When a CloudKit import or setup removes at least half the transactions (the `CloudKit sync reduced the transaction count` event), the app checks the newest backup at once and offers the restore, rather than waiting for the next launch.

## Failed reads

Every fetch or count that would otherwise turn a failure into an empty list or a 0 reports it. Those reads go through `NSManagedObjectContext.fetchReportingFailure` / `countReportingFailure` or `DataController.results(for:)`, which pass on the caller's `#fileID` and `#function`. That covers the lists, insights, graphs, budgets, accounts, transfers, Quick Add templates, widgets, Shortcuts, auto-categorizing, the integrity counts, the CloudKit history read, the backups list (a missing folder is fine and isn't reported), and an interrupted main-currency change that can't be decoded. SwiftUI's `@FetchRequest` doesn't expose its errors, so lists fed that way are only covered by the store-load events.

Each event is named after its call site, for example `Reading data failed in DataController.results`. The function name comes from the source code, not from anything the person typed. Events are grouped by site, entity, error domain and code, and they carry these tags so you can search for them:

- `data.site`: the type and function, for example `Accounts.accountKeys`
- `data.entity`: `Transaction`, `Category`, `Backup`, `PersistentHistory` and so on
- `data.error`: `domain:code`, for example `NSCocoaErrorDomain:134060`

The `data_integrity` context adds `operation` (fetch, count, history, list, decode), `occurrence`, `outOfSpace`, `process` (the app or an extension), and the domain and code chain.

A store that can't be read fails on every screen many times a second, so the reporting is throttled per launch. The first failure at each site is captured, up to 5 events in a launch. After that, and for repeats, a breadcrumb is left on the 2nd, 10th, 100th… occurrence. Extensions queue their events in the app group like the other integrity records, and the app forwards them.

## Opening the store

The app opens the store on a background queue. Until it's open, the window shows the app's background and a glass status at the top ("Opening your data…", or "Updating your data…" when a migration is needed), and nothing reads the store: `ContentView` isn't built, recurring transactions, auto-categorizing and foreground work wait, Shortcuts wait in `requireLoadedStore` and `readInBackground`, and a link from a widget or quick action is held until the home screen appears. Opening used to run on the main thread at launch, so a migration of years of entries sat on the launch screen and could be ended by the watchdog. The widget and intents extensions, unit tests and demo data still open the store before `DataController.init` returns. Breadcrumbs: `opening the store`, `store opened` (with `ms`).

The status lives in its own window above every sheet (under the app lock) and never takes touches. The window is a band centred on the header row of the screen or sheet on top: the log's search row, the add sheet's close-and-Expense row, a sheet's title row (`dataStatusRow()` marks them, `DataStatusLayout` keeps the newest). While the store opens there's no row yet, and the band sits where the log's search row will be. It appears only when a state lasts 0.6 seconds. After launch and after returning to the foreground with mirroring on, it says "Syncing" until an import finishes (for at most 45 seconds), then "Up to date". Offline it says so for 3 seconds. A CloudKit failure other than the network or an expected code shows "iCloud sync hit a problem" for 4 seconds, once per launch. Each status shown leaves a `status shown` breadcrumb.

## The iCloud account before mirroring

Before CloudKit is attached, the background open asks iCloud for the account status and, when there's an account, a hash of the user record ID (3 seconds at most each; the hash stays in the app group and is never sent). CloudKit removes what it mirrored when it finds no account or a different one at setup, and on the first launch after an update the app had no earlier answer to go on: that is DIME-IOS-E, and the likeliest way the 3.0 update emptied stores. So this launch opens the store without CloudKit when:

- iCloud says there's no account or a restricted one, or isn't available. The first time, the person is told sync is paused and their entries are only on this iPhone.
- iCloud doesn't answer and no earlier launch recorded an answer.
- the account differs from the one the last mirrored launch saw. The person is asked whether to sync with the new account. If they agree, a backup is written first and mirroring starts at the next launch; if CloudKit then removes what it held for the old account, the drop check offers that backup.

The preference isn't changed, and Settings › iCloud Sync says why sync is paused.

## Pre-migration copies as backups

Dime started writing backups in 3.0, so someone updating from 2.1.3 has none, and the copy of the store kept before migrating it is the only one. When backups start, each copy in `PreMigrationSnapshots` not yet read is opened (through a scratch copy, with the model it was written by) and written as an ordinary backup dated when the copy was made. Copies with no transactions write nothing. The restore offer and Settings › Backups then treat it like any backup, and a copy with more than twice the store's transactions is offered even when newer backups were written after the loss (DIME-IOS-2G: CloudKit setup with no account emptied two stores seconds after their copies were made). Breadcrumb: `pre-migration copies read`. When the app starts in the background while the iPhone is locked, the copies can't be read; they're read as soon as it's unlocked (breadcrumb `pre-migration copies wait for unlock`), and until then the copy isn't compared with the store. The count of transactions deleted since the copy is reset when the copy is made, not when it's read. Resetting it when reading cleared what was deleted in between. On 3.2.2 an iPhone that had deleted 41 transactions by hand in its previous session reported `deletedSinceCopy` 0 and was told its 13 were far below a copy of 51 (DIME-IOS-6A). While copies are being read, the check for missing data waits for them: on the launch that migrates, the new copy isn't a backup yet, and comparing the store with the previous update's copy read what the person had deleted since as missing (DIME-IOS-6A on 3.2.2).

Only the latest copy read is compared. When it left no backup, because it had no transactions or its backup was pruned, nothing is compared, and an earlier copy is never used in its place. The count of deletes starts over with each copy made, so against an earlier copy it explained nothing. On 3.2.4 and 3.2.5, 7 of 8 DIME-IOS-6A events came from stores that already had no transactions when they were migrated. On 3.2.1 and 3.2.2, a device whose latest copy matched its store was compared with an earlier, far larger copy again once pruning had dropped the latest one and kept the fullest. Earlier copies stay in Settings › Backups, and the checks against the newest backup and after a drop the store saw are unchanged.

## iCloud with no account

The app remembers what CloudKit last said about the iCloud account. When that was no account or a restricted one, the next launch opens the store without mirroring, and the person's sync preference stays as it was. With mirroring on and no account, CloudKit setup failed with 134405 and the transaction count read 0 right after, and CloudKit clears a mirrored store's records when the account goes away. Settings still shows the iCloud status, which asks the person to sign in. The first launch after iCloud reports an account mirrors again.

## Out of storage

Before migrating, the app copies the store only when the volume has room for the copy and for the migration after it (twice the store and its write-ahead log, plus 20 MB). Otherwise it first deletes all but the newest earlier copy, and if that still isn't enough it skips the copy and leaves a `pre-migration snapshot skipped for lack of space` breadcrumb. A copy that fails partway is deleted. When a save fails, the changes stay in the view context and the person is told: "Dime couldn't save your changes", with a storage-specific message when the device is full. The save is tried again each time the app returns to the foreground. A save that fails because the device is full is sent once per app version as `Saving failed: device storage full` (it used to come once per launch as `NSSQLiteErrorDomain: Code: 13`, DIME-IOS-89). Other kinds of save failure are sent once per launch. Repeats are breadcrumbs, since a full disk fails every save after it. The event's numbers are `deletedTransactions`, `deletedCategories` and `pendingObjects`. Until 3.2.3 the first two were `transactions` and `categories`, which read like an emptied store.

## When the store won't open

A store that fails to load no longer crashes the app. The app retries after 0.5, 1, 2 and 4 seconds while it opens the store in the background (not when the device is out of space), and if that fails too it shows a screen that says the data is still on the device, with Try Again and Contact Support, and the error's domain and code. Nothing is changed or deleted. The app tries again by itself when the device is unlocked and when Dime returns to the foreground (`retrying a store that failed to open`, with `trigger`). `Persistent store failed to load` is sent once per launch for each domain and code, with `protectedData` saying whether the device's protected files were readable; repeats are breadcrumbs. DIME-IOS-2S (3.1 (8), NSCocoaErrorDomain 256 with the file present and space free) opened on a retry a second later on one iPhone and failed three taps of Try Again on another. If the failure is the device running out of storage (SQLite code 13, a file write out of space, or ENOSPC anywhere in the error chain), the screen says so and asks the person to free up space first. Only the app migrates the store: the widget and intents extensions open it without migration, so they can't race the app (the cause of `NSMigrationError` 134110 on the first launch after an update) or be stopped partway through by their memory limit. Until the app has migrated the file, an extension leaves it closed and its widgets show nothing; the app reloads them once the migration finishes.

Sheet presentation breadcrumbs record fixed route names as SwiftUI requests sheet content, before it lays out the sheet. They contain no names or IDs from the selected record.

## Tip jar

The tip jar uses StoreKit 2 (`Product.purchase()`), so every tap ends in a result that is recorded. Breadcrumbs mark products loading (`loaded` and `requested` counts, or the error's domain and code), a purchase starting (`product`, `canMakePayments`), and it being cancelled, pending or completed (`source` is `purchase` or `updates`). A purchase that throws is captured as **Tip purchase failed**, and a transaction that fails Apple's verification as **Tip transaction failed verification**, each with the product id and the error's domain and code only. No price, Apple ID or receipt is sent.

## Uploading dSYMs

Release and Archive builds upload each shipping target's dSYM. The run script phase "Upload Debug Symbols" is on `dime`, `ExpenditureWidgetExtension`, and `BudgetIntent`, and it runs `app/scripts/upload-dsyms.sh` last. Shortcuts are compiled into the app, so they are in the app dSYM. The test target does not upload.

The phase runs only when `CONFIGURATION` is `Release` or the build action is an archive (`ACTION=install`). Debug builds, including the GitHub Actions test job, skip it. Project Release already sets `DEBUG_INFORMATION_FORMAT` to `dwarf-with-dsym`, and each shipping target sets the same value on its Release configuration so an extension cannot ship without a dSYM. `ENABLE_USER_SCRIPT_SANDBOXING` is `NO` so the phase can read the dSYM directory and `~/.sentryclirc`.

The phase lists the dSYM's DWARF file and `Info.plist` as input files, so Xcode runs it only after the dSYM has been written. Without them it could run first and upload an older dSYM, or none: that is how 3.1 (8) shipped with dSYM `1175DFB4-60EF-3EC5-923C-7D1690DA19EC` missing from Sentry. The script also compares the dSYM's UUIDs with the built binary's and prints a warning with both when they differ. When that happens, upload the archive's dSYMs by hand after it finishes (Organizer → Show in Finder → Show Package Contents → `dSYMs`):

```sh
sentry-cli debug-files upload --org dime-1x --project dime-ios /path/to/dime.xcarchive/dSYMs
```

A missing `sentry-cli`, a missing token, a missing dSYM, or a failed upload prints a warning and exits 0. That includes Debug builds, simulator builds, and forks that do not have a token. With `VERIFY_ARCHIVED_DSYM=1`, the TestFlight lane waits for Sentry to process the finished archive’s app dSYM before exporting the build. It compares the archived app and dSYM UUIDs and stops before upload if they differ or Sentry rejects the symbols.

### Where the token lives

The token is never committed and is never passed as a command argument. The script checks, in order:

1. The `SENTRY_AUTH_TOKEN` environment variable.
2. A gitignored `.sentryclirc` at the repository root.
3. `~/.sentryclirc`.

Org `dime-1x` and project `dime-ios` are set by the script. They are not secret. The org is on the US region (`sentry.io`), which is sentry-cli's default host.

Create an organization auth token with debug-file upload permission (`project:releases`) under Sentry → Settings → Organization Tokens.

Local archives: put this in `~/.sentryclirc` (or in `.sentryclirc` at the repo root):

```ini
[auth]
token=YOUR_TOKEN
```

Or export `SENTRY_AUTH_TOKEN` in the shell before opening Xcode. Quit and reopen Xcode if it was already open, so the GUI process inherits the variable. Do not put the token in the build phase.

Install the CLI on the machine that archives. The script looks on `PATH`, then Homebrew on Apple Silicon (`/opt/homebrew/bin/sentry-cli`) and Intel (`/usr/local/bin/sentry-cli`), then a `sentry-cli` binary inside the Sentry Cocoa SPM checkout if that package ever provides one. The 9.35.0 package does not, so Homebrew is the path to use:

```sh
brew install getsentry/tools/sentry-cli
```

`getsentry/tools/sentry` is a different formula. It installs the `sentry` binary, and the upload script does not call that binary.

### CI

The Mac build agent archives the `dime` scheme for every merge to `main` and uploads it to TestFlight (see Builds on the Mac in [README.md](README.md)). It reads `SENTRY_AUTH_TOKEN` from `~/.sentryclirc`. That archive is a Release build, so this script runs. GitHub Actions no longer archives or uploads iOS builds.

`.github/workflows/ios.yml` (manual only now) runs tests in Debug and does not upload symbols. There is no Xcode Cloud `ci_scripts` directory. An Xcode Cloud archive would use the same variable: a secret environment variable named `SENTRY_AUTH_TOKEN` on the workflow, and `brew install getsentry/tools/sentry-cli` in `ci_scripts/ci_post_clone.sh`, because the image may not include the CLI.

### Verifying an upload

Archive the `dime` scheme (Product → Archive) with a token and sentry-cli installed. The build log should include `Sentry: dSYM upload finished for dime` and the same line for `ExpenditureWidgetExtension`, and `BudgetIntent`.

Then list what Sentry stored:

```sh
sentry-cli debug-files list --org dime-1x --project dime-ios
```

Match a UUID from that list to the archive with `dwarfdump --uuid` on the `.dSYM` inside the `.xcarchive`. The same files are listed in the Sentry UI under dime-ios → Settings → Debug Files. A crash from a build that uploaded its dSYMs shows file, function, and line. An older event stays unsymbolicated until it is reprocessed.

## App Store privacy

Crash data, performance data, and other diagnostic data are declared in `app/dime/PrivacyInfo.xcprivacy` as collected, not linked to identity, and not used for tracking. The App Store Connect privacy label still has to be updated by hand: Crash Data and Performance Data / Other Diagnostic Data, not linked to the user's identity, not used for tracking.
