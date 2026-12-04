"""App defaults domain <-> diffable repo JSON (conf/<app>/prefs.json), driven by appsync.

plistsync.py <app> backup|restore|seed

backup   live -> repo
restore  quit the app, write the repo settings into the live domain, relaunch
seed     restore once per Mac (make nix); the app writes its own defaults on first launch,
         so only a marker file tells a seeded Mac apart

Device-bound keys (license, permissions, onboarding, window and updater state) never leave the
Mac and are kept from live on restore. Values holding JSON become {"$json": ...} (in strings) or
{"$data": ...} (in Data) so diffs stay readable, and fold back on restore.
"""
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile

CONF = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOME_DIR = os.path.expanduser("~")
SUPPORT = os.path.join(HOME_DIR, "Library/Application Support")

APPS = {
    "dockdoor": {
        "domain": "com.ejbills.DockDoorPro",
        "app": "DockDoor Pro",
        "pgrep": ["-f", "DockDoor Pro.app/Contents/MacOS"],
        "support": "DockDoorPro",
        "icons": "CustomIcons",  # custom icons travel in conf/dockdoor/icons, paths rewritten per Mac
        "json_in": "str",
        "device_keys": {
            "cachedEntitlement",  # license token
            "desktopProfileMapping",  # profile per display and desktop, keyed by local ids
            "desktopProfileSessions",
            "displayProfileMapping",
            "fileTrayPinnedFolders",  # security-scoped bookmarks
            "hasCompletedOnboarding",  # onboarding grants permissions on each Mac
            "knownSettingsSearchIDs",
            "lastAutomaticBackupDate",
            "licenseValidatedBuild",
            "marketplaceWidgetIdsWithUpdates",
            "nativeDockWasAutohidden",
            "seenNewSettingIDs",
            "settingsWindowVisible",
            "setupIntroStep",
            "stashedWindowIDs",
        },
        "device_prefixes": ("SU", "NS"),  # Sparkle updater, AppKit window and panel state
        "secret_markers": ("license_key", "device_id", "signedData"),
    },
    "bettershot": {
        "domain": "com.bettershot.app",
        "app": "BetterShot",
        "pgrep": ["-x", "BetterShot"],
        "support": "BetterShot",
        "icons": None,
        "json_in": "data",
        "device_keys": {
            "bs_fileNameCounter",
            "bs_lastRegionRect",
            "bs_onboardingSeenVersion",  # onboarding grants permissions on each Mac
            "bs_onboardingStep",
            "bs_overlayPinnedDisplayID",
            "bs_releaseNotesSeenVersion",
            "bs_screenCaptureGranted",
        },
        "device_prefixes": ("NS", "SU", "bs_r2_"),  # bs_r2_: cloud upload account
        "secret_markers": (),
    },
}

HOME, ICONS = "@HOME@", "@ICONS@"


class Sync:
    def __init__(self, name, spec, home=HOME_DIR, support=SUPPORT, conf=CONF):
        self.name, self.spec, self.home = name, spec, home
        self.repo = os.path.join(conf, name)
        self.prefs = os.path.join(self.repo, "prefs.json")
        self.repo_icons = os.path.join(self.repo, "icons")
        self.support = os.path.join(support, spec["support"])
        self.live_icons = spec["icons"] and os.path.join(self.support, spec["icons"])

    def fail(self, msg):
        raise SystemExit(f"{self.name}: {msg}")

    def device_bound(self, key):
        return key in self.spec["device_keys"] or key.startswith(self.spec["device_prefixes"])

    def pairs(self, to_repo):
        pairs = [(self.live_icons, ICONS)] if self.live_icons else []  # icons sit under home: first
        pairs.append((self.home, HOME))
        return pairs if to_repo else [(b, a) for a, b in pairs]

    def expand(self, key, value):
        if self.spec["json_in"] == "data":
            if not isinstance(value, (bytes, bytearray)):
                return value
            try:
                return {"$data": json.loads(value)}
            except ValueError:
                self.fail(f"{key} holds non-JSON data; add it to DEVICE_KEYS or handle it")
        if isinstance(value, (bytes, bytearray)):
            self.fail(f"{key} holds binary data; add it to DEVICE_KEYS or handle it")
        if isinstance(value, list):
            return [self.expand(key, v) for v in value]
        if isinstance(value, str) and value[:1] in "{[":
            try:
                return {"$json": json.loads(value)}
            except ValueError:
                return value
        return value

    def backup_plist(self, live_plist):
        with open(live_plist, "rb") as f:
            live = plistlib.load(f)
        synced = {k: self.expand(k, v) for k, v in live.items() if not self.device_bound(k)}
        if self.live_icons:
            os.makedirs(self.repo_icons, exist_ok=True)
            for path in icon_paths(synced, self.live_icons):
                shutil.copy2(path, os.path.join(self.repo_icons, os.path.basename(path)))
        text = json.dumps(rewrite(synced, self.pairs(True)), indent=2, sort_keys=True, ensure_ascii=False) + "\n"
        if any(m in text for m in self.spec["secret_markers"]):
            self.fail("a license field leaked into the synced keys; refusing to write")
        with open(self.prefs, "w") as f:
            f.write(text)

    def restore_plist(self, live_plist, out_plist):
        with open(self.prefs) as f:
            synced = json.load(f)
        with open(live_plist, "rb") as f:
            live = plistlib.load(f)
        merged = {k: v for k, v in live.items() if self.device_bound(k)}
        for key, value in rewrite(synced, self.pairs(False)).items():
            if not self.device_bound(key):
                merged[key] = fold(value)
        with open(out_plist, "wb") as f:
            plistlib.dump(merged, f)

    # Live app and defaults domain.

    def running(self):
        return subprocess.run(["pgrep", "-q", *self.spec["pgrep"]]).returncode == 0

    def quit(self):
        subprocess.run(["osascript", "-e", f'quit app "{self.spec["app"]}"'], capture_output=True)
        for _ in range(50):
            if not self.running():
                return
            subprocess.run(["sleep", "0.1"])
        subprocess.run(["pkill", *self.spec["pgrep"]])

    def apply(self):
        if not os.path.isfile(self.prefs):
            self.fail(f"no {self.prefs}; set {self.spec['app']} up on a Mac, then run appsync backup")
        if self.live_icons:
            os.makedirs(self.live_icons, exist_ok=True)
            for f in os.listdir(self.repo_icons) if os.path.isdir(self.repo_icons) else []:
                shutil.copy(os.path.join(self.repo_icons, f), self.live_icons)
        with tempfile.TemporaryDirectory() as tmp:
            live, new = os.path.join(tmp, "live.plist"), os.path.join(tmp, "new.plist")
            if subprocess.run(["defaults", "export", self.spec["domain"], live], capture_output=True).returncode:
                with open(live, "wb") as f:
                    plistlib.dump({}, f)
            self.restore_plist(live, new)
            subprocess.run(["defaults", "import", self.spec["domain"], new], check=True)

    def run(self, cmd):
        marker = os.path.join(self.support, ".seeded-from-repo")
        if cmd == "backup":
            with tempfile.TemporaryDirectory() as tmp:
                live = os.path.join(tmp, "live.plist")
                subprocess.run(["defaults", "export", self.spec["domain"], live], check=True)
                self.backup_plist(live)
            print(f"saved -> {self.prefs}")
        elif cmd in ("restore", "seed"):
            if cmd == "seed" and os.path.isfile(marker):
                return
            self.quit()
            self.apply()
            if cmd == "seed":
                os.makedirs(self.support, exist_ok=True)
                open(marker, "a").close()
            subprocess.run(["open", "-a", self.spec["app"]], check=True)
            print(f"{self.name}: seeded from {self.prefs}" if cmd == "seed" else f"restored <- {self.prefs}")
        else:
            raise SystemExit(f"usage: plistsync.py {'|'.join(APPS)} backup|restore|seed")


def fold(value):
    if isinstance(value, dict) and set(value) == {"$json"}:
        return json.dumps(value["$json"], separators=(",", ":"))
    if isinstance(value, dict) and set(value) == {"$data"}:
        return json.dumps(value["$data"], separators=(",", ":")).encode()
    if isinstance(value, list):
        return [fold(v) for v in value]
    return value


def rewrite(value, pairs):
    if isinstance(value, str):
        for old, new in pairs:
            value = value.replace(old, new)
        return value
    if isinstance(value, list):
        return [rewrite(v, pairs) for v in value]
    if isinstance(value, dict):
        return {k: rewrite(v, pairs) for k, v in value.items()}
    return value


def icon_paths(value, live_icons):
    if isinstance(value, str):
        return [value] if value.startswith(live_icons + "/") else []
    items = value.values() if isinstance(value, dict) else value if isinstance(value, list) else []
    return [p for v in items for p in icon_paths(v, live_icons)]


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in APPS:
        raise SystemExit(f"usage: plistsync.py {'|'.join(APPS)} backup|restore|seed")
    Sync(sys.argv[1], APPS[sys.argv[1]]).run(sys.argv[2])
