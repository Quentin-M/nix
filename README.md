# nix

## Installation

```
git clone git@github.com:Quentin-M/nix.git ~/.config/nixpkgs
./scripts/install.sh
```

## Post-installation

### MacOS

Launch each app once and grant what it asks in System Settings → Privacy & Security. The apps in
`keepRunning` (`conf/pkgs/homebrew.nix`) start at login and come back whenever they exit, through one launchd
agent each.

| App | Permissions | Notes |
| --- | --- | --- |
| Alfred 5 | Accessibility | Activate the Powerpack (Mega Supporter) license. Settings live in `conf/alfred` (`conf/alfred/README.md`); on a fresh Mac launch Alfred once, then rerun nix for the Cmd+Space hotkey (Spotlight's shortcut is disabled) |
| Dimble | Accessibility, Screen Recording | Screen Recording is optional: animations and Live Activities need it |
| DockDoor Pro | Accessibility, Screen Recording | Replaces the Dock. Settings: `conf/dockdoor/README.md`. Paid: $20 license, 14-day trial |
| Hammerspoon | Accessibility | Volume keys -> Wave Link |
| Better Shot | Screen Recording, Accessibility | Input Monitoring for cursor effects, Microphone/Camera for narrated recordings. Settings: `conf/bettershot/README.md` |
| Stats | | |
| LuLu (personal only) | System Settings → General → Login Items & Extensions → Network Extensions: allow LuLu, then Allow its filter configuration | |
| OpenDisk | Full Disk Access, to scan system folders | |
| Muesli | Microphone, Accessibility, Input Monitoring | Built from STRML's fork: run `make apps` to install or update it. Needs Xcode |

- Set 1Password to Cmd+Shift+P
  - Enable its menu bar icon to keep it alive

- Wave Link: install the Marketplace plugins listed in `conf/wavelink/README.md`

- App settings (DockDoor Pro, Wave Link, BetterShot, Muesli, Alfred): `appsync backup` copies live settings into the
  repo, then commit; `appsync restore` applies the repo settings after a pull

## Update & Testing

Once you have updated any of nixpkgs configuration, execute the following command to update the live configuration & test the changes:
```
git add . && make nix
```

If herdr needs to be fully restarted (not just reloaded with Prefix+r):
```
herdr server stop
```