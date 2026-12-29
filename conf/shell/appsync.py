#!/usr/bin/env python3
"""App settings <-> the private q repo (settings/), a 3-way merge per app. make nix runs it and commits.

appsync [sync|backup|restore] [app ...]

sync     merge what changed on this Mac and in the repo since the last sync, key by key; the first
         sync on a Mac takes the repo settings. Both sides changed one setting: this Mac wins, and
         the repo's value stays in git
backup   this Mac wins everywhere
restore  the repo wins everywhere

settings/followers.json names Macs that only take an app's settings, {"app": ["LocalHostName"]}: for a
Mac without the hardware the settings are about.

The base of the merge is the last synced copy, in ~/.local/state/appsync. An app restarts only when
its live settings must change. Licenses, tokens, permissions, window state and anything naming one
Mac's apps or folders stay on the Mac. Values holding JSON are stored as {"$json": ...} (from
strings) or {"$data": ...} (from Data) so diffs stay readable.
"""
import contextlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass, field

HOME, ICONS, USER = "@HOME@", "@ICONS@", "@USER@"
SECRET = re.compile(r"licen[sc]e|token|secret|(?<!1)password|api_?key|credential|headers|signeddata|device_id", re.I)
MISSING = object()


def run(*cmd, check=True):
    return subprocess.run(cmd, check=check, capture_output=True)


class Unshareable(Exception):
    pass


class Defaults:
    """A preferences domain."""

    json_values = True

    def __init__(self, domain):
        self.domain = domain

    def read(self):
        out = run("defaults", "export", self.domain, "-", check=False)
        return plistlib.loads(out.stdout) if out.returncode == 0 and out.stdout else {}

    def write(self, old, new):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "new.plist")
            with open(path, "wb") as f:
                plistlib.dump(new, f)
            run("defaults", "import", self.domain, path)
        for key in old.keys() - new.keys():  # import only adds and replaces
            run("defaults", "delete", self.domain, key)


class JsonFile:
    """A JSON config file under the home folder."""

    json_values = False

    def __init__(self, path):
        self.path = os.path.expanduser(path)

    def read(self):
        if not os.path.exists(self.path):
            return {}
        with open(self.path) as f:
            return json.load(f)

    def write(self, old, new):
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        with tempfile.NamedTemporaryFile("w", dir=os.path.dirname(self.path), delete=False) as f:
            json.dump(new, f, indent=2, ensure_ascii=False)
        if os.path.exists(self.path):
            shutil.copymode(self.path, f.name)
        os.replace(f.name, self.path)


class LuLuPrefs:
    """LuLu's root-owned preferences, held in memory by its network extension."""

    json_values = False

    def __init__(self, path="/Library/Objective-See/LuLu/preferences.plist"):
        self.path = path

    def read(self):
        try:
            with open(self.path, "rb") as f:
                prefs = plistlib.load(f)
        except FileNotFoundError:
            return None
        except PermissionError:
            prefs = plistlib.loads(run("sudo", "cat", self.path).stdout)
        return prefs if "installTime" in prefs else None  # its welcome window has not run yet

    def write(self, old, new):
        with tempfile.NamedTemporaryFile() as f:
            plistlib.dump(new, f)
            f.flush()
            run("sudo", "install", "-m", "644", "-o", "root", "-g", "wheel", f.name, self.path)
        services = run("launchctl", "print", "system", check=False).stdout.decode()
        for label in sorted(set(re.findall(r"NetworkExtension\.com\.objective-see\.lulu\S*", services))):
            run("sudo", "launchctl", "kickstart", "-k", f"system/{label}")


@dataclass
class App:
    name: str  # /Applications/<name>.app
    repo: str  # under conf/
    store: object
    process: tuple = ()  # pgrep arguments; empty: settings change without quitting the app
    local: str = r"(?!)"  # regex on the start of top-level keys that stay on the Mac
    local_fields: dict = field(default_factory=dict)  # the same, inside one JSON value
    unordered: tuple = ()  # lists the app shuffles on save
    setup: dict = field(default_factory=dict)  # what its first-run wizard would set, until the first of them is
    fallback: dict = field(default_factory=dict)  # what the app picks by itself for now: the repo's value stays
    icons: str = ""  # folder of custom icons, copied to icons/ beside the repo file


SUPPORT = "~/Library/Application Support"
WINDOWS = "NS|SU"  # AppKit window and panel state, Sparkle updater

APPS = {
    "dockdoor": App(
        "DockDoor Pro",
        "dockdoor/prefs.json",
        Defaults("com.ejbills.DockDoorPro"),
        ("-f", "DockDoor Pro.app/Contents/MacOS"),
        WINDOWS + "|cachedEntitlement$"  # license
        "|desktopProfile|displayProfileMapping$"  # profile per display and desktop, keyed by local ids
        "|fileTrayPinnedFolders$"  # security-scoped bookmarks
        "|hasCompletedOnboarding$|setupIntroStep$|knownSettingsSearchIDs$|seenNewSettingIDs$"
        "|lastAutomaticBackupDate$|marketplaceWidgetIdsWithUpdates$|nativeDockWasAutohidden$"
        "|settingsWindowVisible$|stashedWindowIDs$",
        icons=f"{SUPPORT}/DockDoorPro/CustomIcons",
    ),
    "wavelink": App(
        "Elgato Wave Link",
        "wavelink/config.json",
        JsonFile(f"{SUPPORT}/com.elgato.WaveLink3/config.json"),
        ("-x", "WaveLinkMacOS"),
        unordered=("apps", "channelToMix", "devices", "loopbackDevices"),
    ),
    "bettershot": App(
        "BetterShot",
        "bettershot/prefs.json",
        Defaults("com.bettershot.app"),
        ("-x", "BetterShot"),
        WINDOWS + "|bs_r2_"  # cloud upload account
        "|bs_onboarding|bs_screenCaptureGranted$|bs_releaseNotesSeenVersion$"
        "|bs_fileNameCounter$|bs_lastRegionRect$|bs_overlayPinnedDisplayID$",
    ),
    "muesli": App(
        "Muesli",
        "muesli/config.json",
        JsonFile(f"{SUPPORT}/Muesli/config.json"),
        ("-x", "Muesli"),
        "user_name$|contribution_|launch_at_login$"  # launchd starts it
        "|has_completed_onboarding$|onboarding_"
        "|indicator_origin$|saved_floating_indicator_anchor$|time_turner_selected_displays$",
        # Its wizard puts its own hotkey and models over the synced ones. grants.sh does the permissions.
        setup={"has_completed_onboarding": True, "onboarding_use_case": "dictation_and_meetings"},
        # Until the synced speech model is downloaded, it moves meetings to Apple's and saves that.
        fallback={"meeting_transcription_backend": "apple-speech", "meeting_transcription_model": "apple-speech-transcriber"},
    ),
    "bloom": App(
        "Bloom",
        "bloom/prefs.json",
        Defaults("com.asiafu.Bloom"),
        ("-x", "Bloom"),
        WINDOWS + "|BloomAppHasOpened$|BloomTrial|BloomWindowSizeCache"
        "|BloomWorkspaces$|BloomRecent"  # folders open in each tab, folders and servers used lately
        "|BloomViewOptionsDirectory-",  # one key per visited folder, its path in the name
    ),
    "dimble": App(
        "Dimble",
        "dimble/prefs.json",
        Defaults("app.fif7y.Pelmet"),
        ("-x", "Dimble"),
        WINDOWS + r"|app\.fif7y\.Pelmet\.(lastLaunchedBuild|migratedFromNook)$"
        r"|pelmet\.(bundlelessHosts|migratedOrderEditsSeed030|overflowLeftExpanded|screenRecordingPrompted|seededOrderFromBar)$",
        # Keyed by the menu bar apps or displays of one Mac: the layout names every app installed there.
        local_fields={
            "app.fif7y.Pelmet.settings.v1": {
                "displayOverrides",
                "displayRevealTargets",
                "hiddenLiveActivities",
                "itemAliases",
                "itemHotkeys",
                "launchAtLogin",  # launchd starts it
                "onboardingCompleted",
                "orderEdits",
                "sectionModel",
                "seededLiveActivityDefaults",
            }
        },
    ),
    "stats": App(
        "Stats",
        "stats/prefs.json",
        Defaults("eu.exelban.Stats"),
        ("-x", "Stats"),
        WINDOWS + "|remote_|support_|updater_|pause$|setupProcess$|version$"
        "|LaunchAtLoginNext$|runAtLoginInitialized$",  # launchd starts it
    ),
    "hammerspoon": App(
        "Hammerspoon",
        "hammerspoon/prefs.json",
        Defaults("org.hammerspoon.Hammerspoon"),
        ("-x", "Hammerspoon"),
        WINDOWS,
    ),
    "lulu": App(
        "LuLu",
        "lulu/prefs.json",
        LuLuPrefs(),
        local="installTime$|currentProfile$|disabled$|awayRules$|alert",
    ),
}


# Merge.


def by_id(value):
    """{id: item} of a list whose items all carry a unique id, else None."""
    if not isinstance(value, list) or not all(isinstance(v, dict) and isinstance(v.get("id"), str) for v in value):
        return None
    items = {v["id"]: v for v in value}
    return items if len(items) == len(value) else None


def merge(base, live, repo, conflicts, path=""):
    if live == repo or repo == base:
        return live
    if live == base:
        return repo
    if isinstance(live, dict) and isinstance(repo, dict):
        base = base if isinstance(base, dict) else {}
        merged = {}
        for key in [*live, *(k for k in repo if k not in live)]:
            value = merge(base.get(key, MISSING), live.get(key, MISSING), repo.get(key, MISSING), conflicts, f"{path}/{key}")
            if value is not MISSING:
                merged[key] = value
        return merged
    live_ids, repo_ids = by_id(live), by_id(repo)
    if live_ids is not None and repo_ids is not None:
        base_ids = by_id(base) or {}
        items = merge(base_ids, live_ids, repo_ids, conflicts, path)
        order = merge(list(base_ids), list(live_ids), list(repo_ids), [])
        return [items[i] for i in [*order, *(i for i in items if i not in order)] if i in items]
    conflicts.append(path.lstrip("/"))
    return live


# Live values <-> repo values.


def unfold(value):
    """Plist value -> JSON value, with JSON held in strings and Data opened up."""
    if isinstance(value, (bytes, bytearray)):
        try:
            return {"$data": json.loads(value)}
        except ValueError:
            raise Unshareable("binary data") from None
    if isinstance(value, str) and value[:1] in ("{", "["):
        try:
            return {"$json": json.loads(value)}
        except ValueError:
            return value
    if isinstance(value, list):
        return [unfold(v) for v in value]
    if isinstance(value, dict):
        return value if value.keys() in ({"$json"}, {"$data"}) else {k: unfold(v) for k, v in value.items()}
    if not isinstance(value, (str, bool, int, float, type(None))):
        raise Unshareable(type(value).__name__)
    return value


def fold(value):
    if isinstance(value, dict):
        if value.keys() == {"$json"}:
            return json.dumps(value["$json"], separators=(",", ":"))
        if value.keys() == {"$data"}:
            return json.dumps(value["$data"], separators=(",", ":")).encode()
        return {k: fold(v) for k, v in value.items()}
    return [fold(v) for v in value] if isinstance(value, list) else value


def strings(value, f):
    if isinstance(value, str):
        return f(value)
    if isinstance(value, list):
        return [strings(v, f) for v in value]
    return {k: strings(v, f) for k, v in value.items()} if isinstance(value, dict) else value


def refuse_secrets(value):
    if isinstance(value, dict):
        for key, v in value.items():
            if SECRET.search(key) and isinstance(v, str) and v:
                raise Unshareable(f"a secret in {key}")
            refuse_secrets(v)
    elif isinstance(value, list):
        for v in value:
            refuse_secrets(v)


class Sync:
    def __init__(self, key, app, conf, state, home):
        self.key, self.app, self.home = key, app, home
        self.repo_file = os.path.join(conf, app.repo)
        self.repo_icons = os.path.join(os.path.dirname(self.repo_file), "icons")
        self.live_icons = app.icons.replace("~", home, 1)
        self.base_file = os.path.join(state, f"{key}.json")
        self.notes = {}

    def say(self, message):
        print(f"{self.app.name}: {message}")

    def to_repo(self, text):
        if text == os.path.basename(self.home):
            return USER
        for path, name in ((self.live_icons, ICONS), (self.home, HOME)):
            if path:
                text = re.sub(re.escape(path) + r"(?![\w.-])", name, text)
        return text

    def to_live(self, text):
        if text == USER:
            return os.path.basename(self.home)
        return text.replace(ICONS, self.live_icons).replace(HOME, self.home)

    def shared(self, settings):
        """The part of live or repo settings that may travel, in repo form."""
        out = {}
        for key, value in settings.items():
            if re.match(self.app.local, key) or SECRET.search(key):
                continue
            try:
                value = unfold(value) if self.app.store.json_values else value
                if key in self.app.local_fields:
                    if not (isinstance(value, dict) and isinstance(value.get("$data"), dict)):
                        raise Unshareable("an unknown format")
                    fields = self.app.local_fields[key]
                    value = {"$data": {k: v for k, v in value["$data"].items() if k not in fields}}
                refuse_secrets(value)
            except Unshareable as e:
                self.notes[key] = f"{key} holds {e}, kept out of the repo"
                continue
            if key in self.app.unordered and by_id(value) is not None:
                value = sorted(value, key=lambda v: v["id"])
            out[key] = strings(value, self.to_repo)
        return out

    def wizard(self, live, mode):
        """Settings that spare this Mac the app's first-run wizard."""
        return {} if mode == "backup" or live.get(next(iter(self.app.setup), None)) else self.app.setup

    def live_form(self, merged, live, live_shared):
        """Merged settings for this Mac, with everything local kept."""
        new = {k: v for k, v in live.items() if k not in live_shared}
        for key in merged.keys() | (self.app.local_fields.keys() & live_shared.keys()):
            value = strings(merged.get(key, {"$data": {}}), self.to_live)
            if key in self.app.local_fields and key in live_shared:
                mine = {k: v for k, v in json.loads(live[key]).items() if k in self.app.local_fields[key]}
                if key not in merged and not mine:
                    continue
                value["$data"].update(mine)
            new[key] = fold(value) if self.app.store.json_values else value
        return new

    @contextlib.contextmanager
    def stopped(self):
        """The app, quit while its settings change; back as it was after."""
        if not self.app.process:
            yield
            return
        agent = "org.nix-community.home.keep-" + self.app.name.replace(" ", "-")
        domain = f"gui/{os.getuid()}"
        kept = run("launchctl", "print", f"{domain}/{agent}", check=False).returncode == 0
        running = self.running()
        if kept:  # launchd restarts the app the moment it quits
            run("launchctl", "bootout", "--wait", f"{domain}/{agent}", check=False)
        try:
            if running:
                self.quit()
            yield
        finally:
            if kept:
                run("launchctl", "bootstrap", domain, f"{self.home}/Library/LaunchAgents/{agent}.plist")
            elif running:
                run("open", "-g", "-a", self.app.name)

    def running(self):
        return run("pgrep", *self.app.process, check=False).returncode == 0

    def quit(self):
        run("osascript", "-e", f'quit app "{self.app.name}"', check=False)
        for _ in range(100):
            if not self.running():
                return
            time.sleep(0.1)
        run("pkill", *self.app.process, check=False)
        time.sleep(0.5)

    def plan(self, mode, repo):
        """(live, live_shared, merged, conflicts) from the settings as they are now."""
        live = self.app.store.read()
        if live is None:
            return None, {}, {}, []
        shared = self.shared(live)
        if repo is None or mode == "backup":
            return live, shared, shared, []
        base = read_json(self.base_file)
        if mode == "restore" or base is None or not live:
            return live, shared, repo, []
        for key, value in self.app.fallback.items():
            if key in repo and shared.get(key) == value:
                base[key] = value
        conflicts = []
        return live, shared, merge(base, shared, repo, conflicts), conflicts

    def sync(self, mode):
        stored = read_json(self.repo_file)
        repo = None if stored is None else self.shared(stored)
        if repo is None and mode == "restore":
            raise SystemExit(f"no {self.repo_file}")
        live, shared, merged, conflicts = self.plan(mode, repo)
        if live is None or (not live and (repo is None or mode == "backup")):
            self.say("no settings yet, launch it once")
            return
        if merged != shared or self.wizard(live, mode):
            with self.stopped():
                live, shared, merged, conflicts = self.plan(mode, repo)  # the app may save on quit
                if live and not os.path.exists(self.base_file):
                    write_text(self.base_file.replace(".json", ".before.plist"), plistlib.dumps(no_nulls(live)), 0o600)
                self.copy_icons(merged, self.repo_icons, self.live_icons)
                self.app.store.write(live, {**self.live_form(merged, live, shared), **self.wizard(live, mode)})
            self.say("repo -> live: " + (changed(shared, merged) or "first-run wizard skipped"))
        text = to_text(merged)
        if merged != repo or text != to_text(stored):
            self.copy_icons(merged, self.live_icons, self.repo_icons)
            write_text(self.repo_file, text.encode())
            self.say("live -> repo: " + (changed(repo or {}, merged) or "format only"))
        write_text(self.base_file, text.encode(), 0o600)
        for path in conflicts:
            self.say(f"{path} changed on both sides, kept this Mac's; the repo's is in git")
        for note in self.notes.values():
            self.say(note)

    def copy_icons(self, settings, src, dst):
        names = re.findall(ICONS + r'/([^"/]+)', to_text(settings)) if self.live_icons else []
        for name in sorted(set(names)):
            if os.path.exists(os.path.join(src, name)):
                os.makedirs(dst, exist_ok=True)
                shutil.copy(os.path.join(src, name), dst)


def changed(old, new):
    return ", ".join(sorted(k for k in old.keys() | new.keys() if old.get(k, MISSING) != new.get(k, MISSING)))


def no_nulls(value):
    if isinstance(value, dict):
        return {k: no_nulls(v) for k, v in value.items() if v is not None}
    return [no_nulls(v) for v in value if v is not None] if isinstance(value, list) else value


def to_text(value):
    return json.dumps(value, indent=2, sort_keys=True, ensure_ascii=False) + "\n"


def read_json(path):
    if not os.path.exists(path):
        return None
    with open(path) as f:
        return json.load(f)


def write_text(path, data, mode=0o644):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".new", "wb") as f:
        os.fchmod(f.fileno(), mode)
        f.write(data)
    os.replace(path + ".new", path)


def alfred(mode, conf, state):
    """Alfred writes into the repo itself; it rereads the repo on relaunch, so a pull restarts it."""
    if mode == "backup":
        return
    head = run("git", "-C", conf, "log", "-1", "--format=%H", "--", "alfred", check=False).stdout
    seen = os.path.join(state, "alfred.commit")
    known = open(seen, "rb").read() if os.path.exists(seen) else head
    subprocess.run([f"{conf}/alfred/alfred.sh", "restore" if mode == "restore" or head != known else "seed"], check=True)
    write_text(seen, head, 0o600)


def main(argv, home=None):
    # make nix runs this with only nix tools on PATH.
    os.environ["PATH"] += ":/usr/bin:/bin:/usr/sbin:/sbin"
    home = home or os.path.expanduser("~")
    here = os.path.dirname(os.path.realpath(__file__))
    conf = os.environ.get("APPSYNC_CONF") or os.path.normpath(f"{here}/../../../../settings")
    installed = os.environ.get("APPSYNC_APPS", "/Applications")
    state = os.path.join(os.environ.get("XDG_STATE_HOME") or f"{home}/.local/state", "appsync")
    mode, names = (argv[0], argv[1:]) if argv else ("sync", [])
    if mode not in ("sync", "backup", "restore") or any(n not in APPS and n != "alfred" for n in names):
        raise SystemExit(f"usage: appsync [sync|backup|restore] [{'|'.join([*APPS, 'alfred'])} ...]")

    if not os.path.isdir(conf):
        print(f"appsync: warning: no app settings at {conf}, they live in the private q repo; nothing synced", file=sys.stderr)
        return False
    os.makedirs(state, exist_ok=True)
    os.chmod(state, 0o700)  # first-sync copies hold whole configs, API keys included
    failed = False
    host = os.environ.get("APPSYNC_HOST") or run("scutil", "--get", "LocalHostName", check=False).stdout.decode().strip()
    followers = read_json(os.path.join(conf, "followers.json")) or {}
    for key in names or [*APPS, "alfred"]:
        name = APPS[key].name if key in APPS else "Alfred 5"
        if not os.path.isdir(os.path.join(installed, f"{name}.app")):
            continue
        try:
            if key == "alfred":
                alfred(mode, conf, state)
            else:
                follows = mode == "sync" and host in followers.get(key, []) and os.path.exists(os.path.join(conf, APPS[key].repo))
                Sync(key, APPS[key], conf, state, home).sync("restore" if follows else mode)
        except (Exception, SystemExit) as e:
            detail = getattr(e, "stderr", None)
            print(f"{name}: {mode} failed: {e}{' ' + detail.decode().strip() if detail else ''}", file=sys.stderr)
            failed = True
    paths = [os.path.dirname(a.repo) for a in APPS.values()] + ["alfred"]
    paths = [p for p in paths if os.path.isdir(os.path.join(conf, p))]
    pending = run("git", "-C", conf, "status", "--short", "--", *paths, check=False).stdout.decode()
    if pending:
        print(f"appsync: uncommitted in {conf}, make nix commits them\n{pending}", end="")
    return failed


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
