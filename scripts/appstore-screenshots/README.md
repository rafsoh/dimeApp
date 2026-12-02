# App Store screenshots

`capture.sh` writes raw screens to `out/raw/<locale>/{iphone,duo}/`. `generate.sh` only composes screenshots from those captures. It does not build the app or launch the simulators, so once a locale has been captured you can re-compose it — after editing `captions.json` or `compose.swift`, for example — without running `capture.sh` again.

From the repo root:

```bash
scripts/appstore-screenshots/capture.sh
scripts/appstore-screenshots/generate.sh
```

Both scripts take locale codes to run a subset. With no arguments they use every locale in `locales.sh`.

```bash
scripts/appstore-screenshots/capture.sh en-GB uk hi
scripts/appstore-screenshots/generate.sh en-GB ta-IN ur-PK
```

`capture.sh` also takes `--skip-build` and `--only iphone|duo`.

`generate.sh` reads `out/raw/<locale>/` and writes `fastlane/screenshots/<locale>/`. The widgets tile (`08-widgets`) is included only when `widgets/<locale>.png` exists (1320×2868). Locales without that file skip it.

`es-MX` and `fr-CA` are not captured on their own. `generate.sh` copies the `es-ES` and `fr-FR` screenshots into those folders when the source folder is already present.
