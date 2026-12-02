# App Store screenshots

`capture.sh` and `generate.sh` cover every locale in `locales.sh`. With no locale arguments, that is the full set.

From the repo root:

```bash
scripts/appstore-screenshots/capture.sh
scripts/appstore-screenshots/generate.sh
```

Pass locale codes to run a subset, for example `scripts/appstore-screenshots/capture.sh en-GB uk hi`. `capture.sh` also takes `--skip-build` and `--only iphone|duo`.

`generate.sh` reads `out/raw/<locale>/` and writes `fastlane/screenshots/<locale>/`. The widgets tile (`08-widgets`) is included only when `widgets/<locale>.png` exists (1320×2868). Locales without that file skip it.

`es-MX` and `fr-CA` are not captured on their own. `generate.sh` copies the `es-ES` and `fr-FR` screenshots into those folders.
