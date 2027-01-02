# Dime

<p align="center">
  <img src="./docs/assets/hero.png" width="451" style="max-width: 100%; height: auto;" />
</p>

Dime is a 100% free, open-source personal finance tracker built with iOS design guidelines in mind. [Download Dime on the App Store.](https://apps.apple.com/sg/app/dime-budget-expense-tracker/id1635280255)

## App Preview

<p align="center">
  <img src="./docs/assets/3.png" height="300" /> 
  <img src="./docs/assets/4.png" height="300" /> 
  <img src="./docs/assets/5.png" height="300" />
  <img src="./docs/assets/6.png" height="300" />
</p>
<p align="center">
  <img src="./docs/assets/7.png" height="300" />
  <img src="./docs/assets/8.png" height="300" />
  <img src="./docs/assets/9.png" height="300" />
</p>

## Why You’ll Love Dime

- 100% free forever, with no paywall or ads.
- Beautifully iOS-centric design, with simplicity at its core.
- Insightful expenditure breakdowns over various time periods.
- Create budgets based on expense categories and stick to them.
- Create recurring expenses with custom time frames.
- Sync your expenses, categories and budgets with other devices via iCloud.
- Custom reminders to input your expenses.
- Biometric authentication to protect your data.
- Home screen quick actions make capturing new expenses a breeze.
- A gorgeous night theme for dark mode fanatics.
- Informative home and lock screen widgets keep you updated at a glance.

## Apple Watch

The companion targets watchOS 10 and later. For a walkthrough without a paired phone, select the **DimeWatch** scheme and open the interactive previews in [DimeWatchApp.swift](app/DimeWatch/DimeWatchApp.swift). Both previews use sample data.

To test with real data, run **dime** on the paired iPhone first, then **DimeWatch** on the watch. The phone must be reachable. If App Lock is enabled, keep Dime open and unlocked on the phone. Three complications come with it, for watch faces and the Smart Stack:

- **New Transaction** (circular, corner, rectangular) opens the keypad. The rectangle also shows what you've spent today.
- **Spending** (all four accessory sizes) shows what you've spent today, with this week and this month on the rectangle, counted like the Log's totals.
- **Overall Budget** (all four sizes) shows what's left of the overall budget on a gauge.

The iPhone works the totals out and sends them after each change while Dime runs, and the Watch asks for them about hourly in the background. The Watch keeps only the latest totals, in its app group, for the complications to read. They follow the phone's setting for hiding widget amounts when locked. Double Tap presses Continue, Save and Done on watchOS 11 and later. For screenshots of the complications, launch DimeWatch with `-watchPreview complications` (or `complications-over`).

The watch shows up to 50 recent transactions and can add expenses, income and transfers in the phone’s main currency, or in an account’s own currency when it has one. The iPhone writes to its usual Core Data store, including both transfer legs and any debt interest in a single save. Confirmation means the phone committed the write. Backups and optional iCloud sync follow the phone’s normal schedule.

If confirmation is interrupted, the Watch retains only pending IDs and the operation type in a protected file excluded from backup. **Check iPhone** checks those IDs without sending another write, including after a restart. If the phone cannot find the transaction, check the phone log before re-entering it. **Undo** is available on the original confirmation screen for five minutes and refuses to delete changed records.

## How to help

- Please feel free to raise [issues](https://github.com/rafsoh/dimeApp/issues) for any inquiries, suggestions for improvements, or bugs you encounter.
- You're welcome to fork the repository and propose changes through a pull request, although the decision to merge it rests with the project maintainers.
- To follow along with app updates, follow [@budgetwithdime](https://x.com/budgetwithdime) on X / Twitter
- Feel free to drop [Rafael](https://x.com/rafsoh) a DM!

## How to build

### Required

- Xcode

### Build Steps

- Clone this project either via Xcode or terminal:
  `git clone https://github.com/rafsoh/dimeApp.git`
- For branch selection use:
  `--single-branch --branch [branchname]` after `clone`
- After completion, open `dime.xcodeproj` using Xcode.
- Please let all dependecies update automatically but we would recommend to run
  `File > Packages > Resolve Package Versions` to ensure, everything is updated.

Release and Archive builds upload dSYMs to Sentry when a token is available. The build still succeeds without one. Put the token in `~/.sentryclirc`:

```ini
[auth]
token=YOUR_TOKEN
```

Or export `SENTRY_AUTH_TOKEN` in the environment. Do not commit the token. Setup and how to confirm an upload are in [SENTRY.md](SENTRY.md).

Merges to `main` are made, tested and sent to TestFlight by the Mac build agent, described in [Builds on the Mac](#builds-on-the-mac) below. The GitHub workflows are a manual fallback; their secrets and the one-time Apple setup are in [TestFlight](#testflight).

## Builds on the Mac

iOS pull requests are merged, tested and uploaded by a build agent on a Mac, not by GitHub Actions. The code agent and the build agent talk in one Gmail thread, "Dime builds: agent handoff".

1. The code agent sends a numbered request: the base commit on `main`, the pull requests to merge with their full head commits, in order, and the ones not to merge.
2. The build agent merges them locally and runs the same checks `ios.yml` defines: `tools/check_localizations.py`, `tools/check_code.py`, the unit tests on the iPhone Duo, the UI tests on a regular iPhone, and each pull request's `ci-screenshots` block (pushed to the `ci-screenshots` branch and shown on the pull request).
3. Only when the checks pass does it push to `main`, which marks the pull requests merged. Then it runs `fastlane ios testflight` with `TESTFLIGHT_RECORD_VERSION=1` and `VERIFY_ARCHIVED_DSYM=1`, and pushes the `Bump <version> to build <n>` commit.
4. It replies with the test results, the screenshots and the build number once App Store Connect shows the build as valid. Failures come back with the full errors, and nothing is pushed.

The Mac reads the App Store Connect key from `~/.appstoreconnect`, the Sentry token from `~/.sentryclirc`, and signs with the Apple Development identity in its login keychain. It builds only branches of `rafsoh/dimeApp`, never a fork. Android pull requests still build on GitHub (`android.yml`).

## TestFlight

TestFlight builds come only from the Mac build agent (see Builds on the Mac above). GitHub Actions no longer uploads: the old `testflight.yml` workflow was removed after the Mac uploaded 3.2.5 (6).

The lane is `fastlane ios testflight`, run on the Mac with `TESTFLIGHT_RECORD_VERSION=1` and `VERIFY_ARCHIVED_DSYM=1`. It reads the App Store Connect API key from `~/.appstoreconnect/testflight.env` (`ASC_KEY_ID`, `ASC_ISSUER_ID`) and `~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8`. The archive passes `-allowProvisioningUpdates` with that key, and export uses Apple cloud-managed distribution signing, so the Mac needs no local distribution certificate. The Sentry token comes from `~/.sentryclirc` (see [SENTRY.md](SENTRY.md)).

### One-time Apple setup

1. App Store Connect → Users and Access → Integrations → App Store Connect API → Team Keys → Generate a key. The role is **Admin**. Download the `.p8` once (Apple does not offer it again) and note the Key ID and the Issuer ID.
2. The key has to be a team key. Individual keys cannot call the provisioning API.
3. Admin is the role Xcode checks for cloud-managed distribution signing. A Developer or App Manager key fails export with `Cloud signing permission error`.
4. The app's bundle IDs already exist for team `5UNNTHMF44`: `com.rafaelsoh.dime`, `com.rafaelsoh.dime.ExpenditureWidget`, and `com.rafaelsoh.dime.BudgetIntent`.
5. Accept any pending Apple Developer Program agreements. An unsigned agreement fails the upload.

### Build numbers

The build number is chosen at archive time. It is one higher than the newest TestFlight build for that marketing version (`latest_testflight_build_number` via the API key), and kept above `CURRENT_PROJECT_VERSION` when the marketing version is unchanged. A new patch version starts at build 1.

After App Store Connect accepts the upload, the Mac commits `Bump <version> to build <number>` (setting `CURRENT_PROJECT_VERSION`) and fast-forwards `main` to it.

When App Store Connect says the version is closed for new builds, the lane moves to the next patch and uploads again, at most three times. If those versions are closed too, raise `MARKETING_VERSION` in `app/dime.xcodeproj`.

The repository secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, `DEV_CERT_P12_BASE64` and `DEV_CERT_PASSWORD` were only used by the removed workflow and can be deleted from Settings → Secrets and variables → Actions. `SENTRY_AUTH_TOKEN` is not used by any remaining workflow either.

## Keeping the app small

- To see what the app weighs, part by part, run the **iOS build & test** workflow with **app_size** ticked. It runs `tools/app_size.py` on a Release archive.
- Images only the iPhone app shows, and the app icons, go in `app/dime/AppOnly.xcassets`. Everything in `app/dime/Assets.xcassets` is copied into the widgets too.
- The app, the widgets and the Watch app each get their own copy of the translations. The Trim Translations build phase (`app/scripts/trim_translations.py`) drops the lines a target's code never mentions, so write text whole in the code rather than putting it together from pieces.
- After adding a font to `app/dime/Fonts`, run `tools/slim_fonts.py`.

## Third party dependencies

- [Sentry](https://github.com/getsentry/sentry-cocoa) (crash and diagnostic reporting; see [SENTRY.md](SENTRY.md))
- [ConfettiSwiftUI](https://github.com/simibac/ConfettiSwiftUI)
- [Popovers](https://github.com/aheze/Popovers/)
- ScrollViewStyle
- STools

## Licence

This project is licensed under the GNU General Public License v3.0 - see the [LICENSE](LICENSE) file for details.
