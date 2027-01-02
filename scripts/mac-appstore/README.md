# Mac App Store screenshots

To retake the set (2880 × 1800, 16:10, RGB PNG, no alpha; Apple allows up to 10):

1. Run the "iOS build & test" workflow with `mac_store` on. It builds DimeMac Debug on a GitHub Mac, makes a 2x display
   with `retina.m`, and saves the pictures to the `ci-screenshots` branch under `run-<run id>-store`.
2. On a Mac of your own at 2x, `scripts/mac-appstore/capture.sh /path/to/Dime.app OUTDIR` takes the same windows. Take the
   menu bar Quick Add popovers by hand, as described at the end of the script.
3. Put the PNGs in `/mnt/project-files/mac-app/app-store/raw/` and run `python3 scripts/mac-appstore/build_set.py`
   (edit its `P` path if needed). It composes each window on `wallpaper-final.png` (the sunset mesh,
   `mesh.py sunset`) into `final/`.

`-storeShots` is Debug-only: a full week ending today, a month that started three weeks ago, an evening clock so Today is filled, roomy budgets,
filled-in Quick Add and editor, and a 1280 × 800 pt main window.
