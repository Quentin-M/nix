# nix

## Installation

```
git clone git@github.com:Quentin-M/nix.git ~/.config/nixpkgs
./scripts/install.sh
```

## Post-installation

### MacOS

Allow Hammerspoon under Privacy & Security → Accessibility once. `make nix` then has it click through the other
apps' permissions (`conf/shell/grants.sh`); macOS still asks for Touch ID or the password. Muesli's microphone
is accepted the same way; Better Shot's microphone and camera still ask on first use. The apps in
`keepRunning` (`conf/pkgs/homebrew.nix`) start at login and come back whenever they exit, through one launchd
agent each.

| App | Permissions | Notes |
| --- | --- | --- |
| Alfred 5 | Accessibility | Activate the Powerpack (Mega Supporter) license. Settings live in the private q repo (`settings/alfred/README.md`); on a fresh Mac launch Alfred once, then rerun nix for the Cmd+Space hotkey (Spotlight's shortcut is disabled) |
| Dimble | Accessibility, Screen Recording | Built from our fork by `make nix` (`make apps` alone too). Needs Xcode. Screen Recording is optional: animations and Live Activities need it |
| DockDoor Pro | Accessibility, Screen Recording | Replaces the Dock. Settings: `conf/dockdoor/README.md`. Paid: $20 license, 14-day trial |
| Hammerspoon | Accessibility | Volume keys -> Wave Link |
| Better Shot | Screen Recording, Accessibility | Input Monitoring for cursor effects, Microphone/Camera for narrated recordings. Settings: `conf/bettershot/README.md` |
| Stats | | |
| LuLu (personal only) | System Settings → General → Login Items & Extensions → Network Extensions: allow LuLu, then Allow its filter configuration | |
| OpenDisk | Full Disk Access, to scan system folders | |
| Muesli | Microphone, Accessibility, Input Monitoring | Built from STRML's fork by `make nix` (`make apps` alone too). Needs Xcode |

- Set 1Password to Cmd+Shift+P
  - Enable its menu bar icon to keep it alive

- Wave Link: its plugins come from the private q repo (`conf/wavelink/README.md`)

- App settings (DockDoor Pro, Wave Link, BetterShot, Muesli, Bloom, Dimble, Stats, Hammerspoon, LuLu, Alfred) sync
  on every `make nix`: a three-way merge against the last sync, so changes made on this Mac land in `settings/` of
  the private q repo (`make nix` commits and pushes them) and pulled changes land in the apps. If both sides changed
  a setting, this Mac wins; one listed in `settings/followers.json` only takes that app's settings. Without the q checkout around this repo, `make nix` warns and syncs nothing.
  - `appsync` runs the merge alone; `appsync backup|restore [app]` makes this Mac or the repo win everywhere
  - Licenses, tokens, permissions, Dimble's icon layout and LuLu's rules stay on each Mac

## Update & Testing

Once you have updated any of nixpkgs configuration, execute the following command to update the live configuration & test the changes:
```
git add . && make nix
```

If herdr needs to be fully restarted (not just reloaded with Prefix+r):
```
herdr server stop
```