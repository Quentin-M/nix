# DockDoor Pro

DockDoor Pro replaces the macOS Dock. It has no iCloud sync, so `settings/dockdoor/` in the private q repo
carries its settings:

- `prefs.json` - every setting, dock profiles and widgets included. Every Mac gets the same
  file; pick the profile for the machine inside DockDoor.
- `icons/` - custom dock icons, referenced as `@ICONS@/<uuid>.png`.

`make nix` syncs them (`appsync`, see the root README).

The license token, updater state, window frames, onboarding state, file-tray bookmarks and the
profile picked per display stay on each Mac (`../shell/appsync.py`). Grant
Accessibility and Screen Recording once per Mac.

`nas-folder.swift` draws an SF Symbol embossed on the macOS folder icon, like Downloads:
`swift nas-folder.swift out.png "$(mktemp -d)" server.rack`.
