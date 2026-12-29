# BetterShot

BetterShot has no sync of its own, so `settings/bettershot/prefs.json` in the private q repo carries its settings: after-capture actions,
the floating preview layout, region selection, annotation style and the default beautifier look.
Presets BetterShot stores as JSON data appear as `{"$data": ...}`; the save folder is written
under `@HOME@`.

`make nix` syncs them (`appsync`, see the root README).

Permissions, onboarding, the last region, the file name counter and the cloud upload account stay
on each Mac (`../shell/appsync.py`).
