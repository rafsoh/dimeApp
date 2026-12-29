# Mac App Store screenshots

To retake the set (2880 × 1800, 16:10, RGB PNG, no alpha; Apple allows up to 10):

1. On the build Mac at 2x Retina, build DimeMac Debug and run
   `scripts/mac-appstore/capture.sh /path/to/Dime.app OUTDIR`. It relaunches Dime with
   `-demoData empty -macDemo -storeShots` and captures only Dime's window (`screencapture -o -l`).
2. Capture the menu bar Quick Add popovers by hand, as described at the end of the script
   (`10-quick-add-light.png`, `11-quick-add-dark.png`).
3. Put the PNGs in `/mnt/project-files/mac-app/app-store/raw/` and run `python3 scripts/mac-appstore/build_set.py`
   (edit its `P` path if needed). It composes each window on `wallpaper-final.png` (the sunset mesh,
   `mesh.py sunset`) into `final/`.

`-storeShots` is Debug-only: a full week ending today, an evening clock so Today is filled, roomy budgets,
filled-in Quick Add and editor, and a 1280 × 800 pt main window.
