"""appsync.py between two scratch Macs sharing one repo, with stub defaults, launchctl, osascript, open,
pgrep, sudo: no real app or setting is touched.

python3 -I appsync_test.py
"""
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile

here = os.path.dirname(os.path.abspath(__file__))
tmp = os.path.realpath(tempfile.mkdtemp())
conf, apps, stubs = (os.path.join(tmp, d) for d in ("conf", "apps", "bin"))
failed = 0

STUB = f"""#!{sys.executable}
import os, plistlib, sys
home, name, args = os.environ["HOME"], os.path.basename(sys.argv[0]), sys.argv[1:]
running = os.path.join(home, "running")
if name != "defaults" and name != "pgrep" and args[:1] != ["print"]:
    open(os.path.join(home, "calls"), "a").write(" ".join([name, *args[:2]]) + "\\n")
if name == "defaults":
    path = os.path.join(home, args[1] + ".plist")
    old = plistlib.load(open(path, "rb")) if os.path.exists(path) else {{}}
    if args[0] == "export":
        sys.stdout.buffer.write(plistlib.dumps(old))
    elif args[0] == "import":  # merges, like the real one
        plistlib.dump({{**old, **plistlib.load(open(args[2], "rb"))}}, open(path, "wb"))
    elif args[0] == "delete":
        del old[args[2]]
        plistlib.dump(old, open(path, "wb"))
elif name == "pgrep":
    sys.exit(not os.path.exists(running))
elif name == "osascript":
    os.path.exists(running) and os.remove(running)
elif name == "launchctl" and args[0] == "print":
    if args[1] == "system":
        print("  42 - NetworkExtension.com.objective-see.lulu.extension.4.6.0")
    else:
        sys.exit(not os.path.exists(os.path.join(home, "agent")))
elif name == "sudo" and args[0] == "install":
    import shutil
    shutil.copy(args[-2], args[-1])
"""


def check(want, got, label):
    global failed
    failed |= want != got
    print(("ok   " if want == got else "FAIL ") + label + ("" if want == got else f": want {want!r} got {got!r}"))


class Mac:
    def __init__(self, user):
        self.home = os.path.join(tmp, "Users", user)
        os.makedirs(self.home)

    def path(self, name):
        return os.path.join(self.home, name)

    def put(self, domain, settings):
        with open(self.path(domain + ".plist"), "wb") as f:
            plistlib.dump(settings, f)

    def get(self, domain):
        with open(self.path(domain + ".plist"), "rb") as f:
            return plistlib.load(f)

    def appsync(self, *args):
        open(self.path("calls"), "w").close()
        env = {"HOME": self.home, "PATH": f"{stubs}:/usr/bin:/bin", "APPSYNC_CONF": conf, "APPSYNC_APPS": apps, "APPSYNC_HOST": os.path.basename(self.home)}
        r = subprocess.run([sys.executable, "-I", f"{here}/appsync.py", *args], env=env, capture_output=True, text=True)
        self.out = r.stdout + r.stderr
        with open(self.path("calls")) as f:
            self.calls = f.read().splitlines()
        return r.returncode


def install(*names):
    shutil.rmtree(apps, ignore_errors=True)
    for name in names:
        os.makedirs(f"{apps}/{name}.app")


def repo(path):
    with open(f"{conf}/{path}") as f:
        return json.load(f)


def put_repo(path, value):
    os.makedirs(os.path.dirname(f"{conf}/{path}"), exist_ok=True)
    with open(f"{conf}/{path}", "w") as f:
        json.dump(value, f)


os.makedirs(stubs)
os.makedirs(conf)
for name in ("defaults", "pgrep", "osascript", "launchctl", "open", "sudo", "pkill"):
    with open(f"{stubs}/{name}", "w") as f:
        f.write(STUB)
    os.chmod(f"{stubs}/{name}", 0o755)
alice, bob = Mac("alice"), Mac("bob")

# Stats, a flat domain: the merge itself.
install("Stats")
STATS = "eu.exelban.Stats"
alice.put(STATS, {"CPU": 1, "RAM": 1, "Old": 1, "remote_id": "ALICE", "Clock_list": b'[{"tz":"local"}]'})
open(alice.path("running"), "w").close()
check(0, alice.appsync(), "first Mac: sync")
check({"CPU": 1, "RAM": 1, "Old": 1, "Clock_list": {"$data": [{"tz": "local"}]}}, repo("stats/prefs.json"), "first Mac: settings land in the repo, account id stays")
check([], alice.calls, "first Mac: backing up leaves the app running")

bob.put(STATS, {"CPU": 9, "Extra": 1, "remote_id": "BOB"})
check(0, bob.appsync(), "second Mac: sync")
check({"CPU": 1, "RAM": 1, "Old": 1, "Clock_list": b'[{"tz":"local"}]', "remote_id": "BOB"}, bob.get(STATS), "second Mac: takes the repo settings, keeps its account id")
with open(bob.path(".local/state/appsync/stats.before.plist"), "rb") as f:
    check({"CPU": 9, "Extra": 1, "remote_id": "BOB"}, plistlib.load(f), "second Mac: its settings from before are saved")

alice.put(STATS, {"CPU": 2, "RAM": 1, "remote_id": "ALICE", "Clock_list": b'[{"tz":"local"}]'})
bob.put(STATS, {**bob.get(STATS), "RAM": 3})
alice.appsync()
open(bob.path("running"), "w").close()
check(0, bob.appsync(), "changes on both Macs: sync")
check({"CPU": 2, "RAM": 3, "Clock_list": b'[{"tz":"local"}]', "remote_id": "BOB"}, bob.get(STATS), "changes on both Macs: merged, the deleted key is gone")
check({"CPU": 2, "RAM": 3, "Clock_list": {"$data": [{"tz": "local"}]}}, repo("stats/prefs.json"), "changes on both Macs: repo holds both")
check(['osascript -e quit app "Stats"', "open -g -a"], bob.calls, "changes on both Macs: running app quits and comes back")
check((0, [], ""), (bob.appsync(), bob.calls, bob.out), "nothing changed: silent, no restart")

alice.appsync()
alice.put(STATS, {**alice.get(STATS), "CPU": 5})
bob.put(STATS, {**bob.get(STATS), "CPU": 6})
alice.appsync()
bob.appsync()
check((6, 6), (bob.get(STATS)["CPU"], repo("stats/prefs.json")["CPU"]), "conflict: this Mac wins")
check(True, "CPU changed on both sides" in bob.out, "conflict: reported")
alice.put(STATS, {**alice.get(STATS), "CPU": 7})
open(alice.path("agent"), "w").close()
check(0, alice.appsync("restore", "stats"), "restore")
check(6, alice.get(STATS)["CPU"], "restore: repo wins")
check(["launchctl bootout --wait", "launchctl bootstrap gui/" + str(os.getuid())], [c for c in alice.calls if "launchctl" in c], "restore: launchd agent unloaded, then loaded")
alice.put(STATS, {**alice.get(STATS), "CPU": 8})
alice.appsync("backup")
check(8, repo("stats/prefs.json")["CPU"], "backup: this Mac wins")

bob.put(STATS, {})
bob.appsync()
check((8, 8), (bob.get(STATS)["CPU"], repo("stats/prefs.json")["CPU"]), "wiped settings: restored from the repo, repo untouched")
put_repo("stats/prefs.json", {**repo("stats/prefs.json"), "remote_id": "LEAK"})
alice.appsync()
check(("ALICE", False), (alice.get(STATS)["remote_id"], "remote_id" in repo("stats/prefs.json")), "local key in the repo: ignored and removed")
with open(f"{conf}/stats/prefs.json", "w") as f:
    f.write("<<<<<<< HEAD")
before = alice.get(STATS)
check((1, before), (alice.appsync(), alice.get(STATS)), "git conflict markers: fails, settings untouched")

# Bloom: secrets, folders, the home folder's name.
install("Bloom")
BLOOM = "com.asiafu.Bloom"
alice.put(BLOOM, {
    "Shallow": False,
    "BloomFavorites": [json.dumps({"title": "alice", "url": f"file://{alice.home}/"}), json.dumps({"url": f"file://{alice.home}-old/"})],
    "BloomLicenseKey": "ALICE-KEY",
    "NewAuthToken": "ALICE-TOKEN",
    "Nested": json.dumps({"apiKey": "ALICE-NESTED"}),
    "Blob": b"\x00\x01",
    "BloomWorkspaces": ["Secret"],
    f"BloomViewOptionsDirectory-{alice.home}/Secret": "{}",
})
alice.appsync()
check({"Shallow": False, "BloomFavorites": [{"$json": {"title": "@USER@", "url": "file://@HOME@/"}}, {"$json": {"url": f"file://{alice.home}-old/"}}]},
      repo("bloom/prefs.json"), "bloom: no license, token, nested secret, binary or folder in the repo")
check(True, "Nested holds a secret in apiKey" in alice.out and "Blob holds binary data" in alice.out, "bloom: kept values are reported")
bob.put(BLOOM, {"BloomLicenseKey": "BOB-KEY"})
bob.appsync()
check({"title": "bob", "url": f"file://{bob.home}/"}, json.loads(bob.get(BLOOM)["BloomFavorites"][0]), "bloom: home favorite follows the Mac")
check("BOB-KEY", bob.get(BLOOM)["BloomLicenseKey"], "bloom: license kept")

# Dimble: one JSON value holds preferences and the icon layout.
install("Dimble")
DIMBLE, KEY = "app.fif7y.Pelmet", "app.fif7y.Pelmet.settings.v1"
alice.put(DIMBLE, {KEY: b'{"delay":5,"style":"a","onboardingCompleted":true,"sectionModel":["corp.agent"]}'})
alice.appsync()
check({KEY: {"$data": {"delay": 5, "style": "a"}}}, repo("dimble/prefs.json"), "dimble: no layout in the repo")
put_repo("dimble/prefs.json", {KEY: {"$data": {"delay": 5, "style": "a", "sectionModel": ["evil"], "onboardingCompleted": True}}})
bob.put(DIMBLE, {})
bob.appsync()
check({"delay": 5, "style": "a"}, json.loads(bob.get(DIMBLE)[KEY]), "dimble: new Mac takes preferences, never a layout from the repo")
bob.put(DIMBLE, {KEY: b'{"delay":7,"style":"a","sectionModel":["home.app"]}'})
alice.put(DIMBLE, {KEY: b'{"delay":5,"style":"b","onboardingCompleted":true,"sectionModel":["corp.agent"]}'})
alice.appsync()
bob.appsync()
check({"delay": 7, "style": "b", "sectionModel": ["home.app"]}, json.loads(bob.get(DIMBLE)[KEY]), "dimble: merges inside the value, keeps this Mac's layout")
for command in ("sync", "restore"):
    kept = repo("dimble/prefs.json")
    put_repo("dimble/prefs.json", {})
    bob.appsync(command)
    check({"sectionModel": ["home.app"]}, json.loads(bob.get(DIMBLE)[KEY]), f"dimble: {command} of a repo without the value keeps this Mac's layout")
    put_repo("dimble/prefs.json", kept)
    bob.appsync("restore")
alice.put(DIMBLE, {KEY: b"not json"})
check((0, {KEY: {"$data": {"delay": 7, "style": "b"}}}), (alice.appsync("restore"), repo("dimble/prefs.json")), "dimble: malformed value replaced from the repo")

# Wave Link: lists matched by id, whatever order the app saves them in.
install("Elgato Wave Link")
WAVE = "Library/Application Support/com.elgato.WaveLink3/config.json"


def wave(mac, value=None):
    if value is None:
        with open(mac.path(WAVE)) as f:
            return json.load(f)
    os.makedirs(os.path.dirname(mac.path(WAVE)), exist_ok=True)
    with open(mac.path(WAVE), "w") as f:
        json.dump(value, f)


wave(alice, {"channelToMix": [{"id": "b", "v": 1}, {"id": "a", "v": 1}], "mixes": [{"id": "z", "v": 1}, {"id": "y", "v": 1}]})
alice.appsync()
bob.appsync()
check([{"id": "a", "v": 1}, {"id": "b", "v": 1}], wave(bob)["channelToMix"], "wavelink: Mac without a config gets the repo one")
wave(alice, {"channelToMix": [{"id": "a", "v": 1}, {"id": "b", "v": 1}], "mixes": [{"id": "z", "v": 1}, {"id": "y", "v": 1}]})
check((0, ""), (alice.appsync(), alice.out), "wavelink: a shuffled list is no change")
wave(alice, {"channelToMix": [{"id": "a", "v": 2}, {"id": "b", "v": 1}], "mixes": [{"id": "z", "v": 1}, {"id": "y", "v": 1}, {"id": "n", "v": 1}]})
wave(bob, {"channelToMix": [{"id": "b", "v": 3}, {"id": "a", "v": 1}], "mixes": [{"id": "z", "v": 4}]})
alice.appsync()
bob.appsync()
check({"channelToMix": [{"id": "a", "v": 2}, {"id": "b", "v": 3}], "mixes": [{"id": "z", "v": 4}, {"id": "n", "v": 1}]}, wave(bob), "wavelink: edits, an added and a deleted mix all merge")
check(False, "changed on both sides" in bob.out, "wavelink: no conflict")
pro = {"channelToMix": [{"id": "a", "v": 5}], "mixes": [{"id": "z", "v": 5}]}
put_repo("followers.json", {"wavelink": ["bob"]})
put_repo("wavelink/config.json", pro)
wave(bob, {"channelToMix": [], "mixes": [{"id": "z", "v": 9}]})
bob.appsync()
check((pro, pro), (wave(bob), repo("wavelink/config.json")), "followers: takes the repo's settings, sends none")
wave(alice, {**pro, "mixes": [{"id": "z", "v": 6}]})
alice.appsync("backup", "wavelink")
check(6, repo("wavelink/config.json")["mixes"][0]["v"], "followers: other Macs still send theirs")
os.remove(os.path.join(conf, "followers.json"))
bob.appsync()

# Muesli: API keys stay, through a restore too.
install("Muesli")
MUESLI = "Library/Application Support/Muesli/config.json"
os.makedirs(os.path.dirname(alice.path(MUESLI)))
with open(alice.path(MUESLI), "w") as f:
    json.dump({"hotkey": {"keyCode": 63}, "openai_api_key": "k", "user_name": "A"}, f)
alice.appsync()
check({"hotkey": {"keyCode": 63}}, repo("muesli/config.json"), "muesli: no key or name in the repo")
put_repo("muesli/config.json", {"hotkey": {"keyCode": 61}})
alice.appsync()
with open(alice.path(MUESLI)) as f:
    done = {"has_completed_onboarding": True, "onboarding_use_case": "dictation_and_meetings"}
    check({"hotkey": {"keyCode": 61}, "openai_api_key": "k", "user_name": "A", **done}, json.load(f), "muesli: pulled hotkey applied, API key kept, wizard skipped")

with open(alice.path(MUESLI), "w") as f:
    json.dump({"hotkey": {"keyCode": 61}, "has_completed_onboarding": True, "onboarding_use_case": "x", "launch_at_login": True}, f)
alice.appsync()
check({"hotkey": {"keyCode": 61}}, repo("muesli/config.json"), "muesli: onboarding and login start stay on the Mac")
with open(alice.path(MUESLI)) as f:
    check("x", json.load(f)["onboarding_use_case"], "muesli: a finished wizard is left alone")
with open(alice.path(MUESLI), "w") as f:
    json.dump({"hotkey": {"keyCode": 61}, "has_completed_onboarding": False, "onboarding_use_case": "dictation"}, f)
alice.appsync()
with open(alice.path(MUESLI)) as f:
    check({"hotkey": {"keyCode": 61}, **done}, json.load(f), "muesli: wizard skipped with nothing else to sync")
put_repo("muesli/config.json", {"hotkey": {"keyCode": 61}, "meeting_transcription_backend": "parakeet"})
alice.appsync()
with open(alice.path(MUESLI), "w") as f:
    json.dump({"hotkey": {"keyCode": 61}, **done, "meeting_transcription_backend": "apple-speech"}, f)
alice.appsync()
with open(alice.path(MUESLI)) as f:
    check(["parakeet"] * 2, [c["meeting_transcription_backend"] for c in (json.load(f), repo("muesli/config.json"))], "muesli: its stand-in speech model never reaches the repo")

# DockDoor: icon files travel with the settings.
install("DockDoor Pro")
DOCK, icons = "com.ejbills.DockDoorPro", "Library/Application Support/DockDoorPro/CustomIcons"
os.makedirs(alice.path(icons))
with open(alice.path(icons + "/A.png"), "w") as f:
    f.write("PNG")
alice.put(DOCK, {"icon": alice.path(icons + "/A.png"), "cachedEntitlement": "T"})
alice.appsync()
check(({"icon": "@ICONS@/A.png"}, True), (repo("dockdoor/prefs.json"), os.path.exists(f"{conf}/dockdoor/icons/A.png")), "dockdoor: icon copied into the repo")
bob.put(DOCK, {})
bob.appsync()
check((bob.path(icons + "/A.png"), True), (bob.get(DOCK)["icon"], os.path.exists(bob.path(icons + "/A.png"))), "dockdoor: icon reaches the other Mac")

# LuLu: root-owned file, extension restarted. Its path is absolute, so the store is driven directly.
sys.path.insert(0, here)
sys.dont_write_bytecode = True
import appsync  # noqa: E402

os.environ.update(HOME=alice.home, PATH=f"{stubs}:/usr/bin:/bin")
prefs = os.path.join(tmp, "lulu.plist")
app = appsync.APPS["lulu"]
app.store = appsync.LuLuPrefs(prefs)


def lulu():
    open(alice.path("calls"), "w").close()
    appsync.Sync("lulu", app, conf, os.path.join(tmp, "state"), alice.home).sync("sync")
    with open(alice.path("calls")) as f:
        return f.read().splitlines()


lulu()
check(False, os.path.exists(f"{conf}/lulu"), "lulu: not set up yet, skipped")
with open(prefs, "wb") as f:
    import datetime
    plistlib.dump({"blockMode": False, "allowApple": True, "installTime": datetime.datetime(2026, 1, 1), "alertShowOptions": True}, f)
check([], lulu(), "lulu: backup needs no root")
check({"blockMode": False, "allowApple": True}, repo("lulu/prefs.json"), "lulu: repo holds only preferences")
put_repo("lulu/prefs.json", {"blockMode": True, "allowApple": True})
check(["sudo install -m", "sudo launchctl kickstart"], lulu(), "lulu: pulled change installed, extension restarted")
with open(prefs, "rb") as f:
    check({"blockMode": True, "allowApple": True, "installTime": datetime.datetime(2026, 1, 1), "alertShowOptions": True}, plistlib.load(f), "lulu: change applied, local state kept")

# Alfred: seeded while the repo stands still, relaunched after a pull. One failing app fails the run, not the others.
install("Alfred 5", "Stats")
os.makedirs(f"{conf}/alfred")
with open(f"{conf}/alfred/alfred.sh", "w") as f:
    f.write('#!/bin/bash\necho "alfred $1" >> "$HOME/calls"\n')
os.chmod(f"{conf}/alfred/alfred.sh", 0o755)
git = ["git", "-C", conf, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"]


def commit():
    subprocess.run([*git, "add", "-A"], check=True)
    subprocess.run([*git, "commit", "-qm", "x"], check=True)


subprocess.run([*git, "init", "-q"], check=True)
commit()
check((1, ["alfred seed"]), (alice.appsync(), alice.calls), "alfred: seeded although Stats failed")
with open(f"{conf}/alfred/new", "w") as f:
    f.write("x")
commit()
alice.appsync()
check(["alfred restore"], alice.calls, "alfred: relaunched after a pull")
alice.appsync()
check(["alfred seed"], alice.calls, "alfred: once")
check((1, True), (alice.appsync("nope"), "usage:" in alice.out), "unknown command refused")

# First-sync copies hold API keys: private, also in a state folder that was open before.
install("Muesli")
state = bob.path(".local/state/appsync")
os.chmod(state, 0o755)
os.makedirs(os.path.dirname(bob.path(MUESLI)))
with open(bob.path(MUESLI), "w") as f:
    json.dump({"hotkey": {"keyCode": 1}, "openai_api_key": "k"}, f)
os.umask(0o022)
bob.appsync()
with open(state + "/muesli.before.plist", "rb") as f:
    check("k", plistlib.load(f)["openai_api_key"], "state: first-sync copy is complete")
check(["0o700", "0o600", "0o600"], [oct(os.stat(state + p).st_mode & 0o777) for p in ("", "/muesli.before.plist", "/muesli.json")], "state: folder and files private under umask 022")

shutil.rmtree(tmp)
sys.exit(failed)
