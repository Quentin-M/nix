"""plistsync backup/restore on synthetic plists, per app: device keys stay local, JSON values
round-trip readable, home and icon paths rewritten, unsafe values refused.

python3 -I plistsync_test.py
"""
import importlib.util
import json
import os
import plistlib
import sys
import tempfile

here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("plistsync", os.path.join(here, "plistsync.py"))
ps = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ps)

tmp = tempfile.mkdtemp()
failed = 0


def check(want, got, label):
    global failed
    ok = want == got
    failed |= not ok
    print(("ok   " if ok else "FAIL ") + label + ("" if ok else f": want {want!r} got {got!r}"))


def sync(app, home):
    os.makedirs(os.path.join(tmp, "conf", app), exist_ok=True)
    return ps.Sync(app, ps.APPS[app], home=home, support=os.path.join(tmp, home.strip("/"), "support"), conf=os.path.join(tmp, "conf"))


def plist(name, data):
    path = os.path.join(tmp, name)
    with open(path, "wb") as f:
        plistlib.dump(data, f)
    return path


def refused(s, data, label):
    try:
        s.backup_plist(plist("bad.plist", data))
        check("refused", "accepted", label)
    except SystemExit as e:
        check(True, str(e).startswith(s.name + ": "), label)


# BetterShot: JSON presets live in Data values.
alice, bob = sync("bettershot", "/Users/alice"), sync("bettershot", "/Users/bob")
alice.backup_plist(plist("bs_a.plist", {
    "bs_copyAfterSave": True,
    "bs_saveDirectory": "/Users/alice/Pictures/Screenshots",
    "annotationStylePreset": b'{"strokeWidth":4,"swatchID":"red"}',
    "bs_lastRegionRect": "{{1, 2}, {3, 4}}",
    "bs_screenCaptureGranted": True,
    "bs_r2_publicBaseURL": "https://bucket.example",
    "NSWindow Frame Settings": "0 0 10 10",
}))
bob.restore_plist(plist("bs_b.plist", {
    "bs_copyAfterSave": False,
    "bs_lastRegionRect": "{{9, 9}, {9, 9}}",
    "bs_screenCaptureGranted": False,
    "bs_r2_publicBaseURL": "https://other.example",
}), os.path.join(tmp, "bs_out.plist"))
repo = json.load(open(alice.prefs))
out = plistlib.load(open(os.path.join(tmp, "bs_out.plist"), "rb"))
check(["annotationStylePreset", "bs_copyAfterSave", "bs_saveDirectory"], sorted(repo), "bettershot: repo holds only shared keys")
check("@HOME@/Pictures/Screenshots", repo["bs_saveDirectory"], "bettershot: repo has no home path")
check({"$data": {"strokeWidth": 4, "swatchID": "red"}}, repo["annotationStylePreset"], "bettershot: Data preset readable in repo")
check(True, out["bs_copyAfterSave"], "bettershot: restore applies shared settings")
check("/Users/bob/Pictures/Screenshots", out["bs_saveDirectory"], "bettershot: restore rewrites home")
check(bytes, type(out["annotationStylePreset"]), "bettershot: Data preset restored as Data")
check({"strokeWidth": 4, "swatchID": "red"}, json.loads(out["annotationStylePreset"]), "bettershot: Data preset round-trips")
check("{{9, 9}, {9, 9}}", out["bs_lastRegionRect"], "bettershot: device key kept from live")
check(False, out["bs_screenCaptureGranted"], "bettershot: permission flag kept from live")
check("https://other.example", out["bs_r2_publicBaseURL"], "bettershot: cloud account kept from live")
check(False, "NSWindow Frame Settings" in out, "bettershot: window state not imported")
refused(alice, {"blob": b"\x00\x01"}, "bettershot: non-JSON data refused")

# DockDoor: JSON lives in strings, custom icons travel with the repo.
alice, bob = sync("dockdoor", "/Users/alice"), sync("dockdoor", "/Users/bob")
os.makedirs(alice.live_icons)
open(os.path.join(alice.live_icons, "A.png"), "w").write("PNG")
alice.backup_plist(plist("dd_a.plist", {
    "previewWidth": 300,
    "profiles": '{"name":"work","dock":["/Users/alice/Apps/X.app"]}',
    "widgets": ['[1,{"a":"b"}]', "plain", "{not json"],
    "customIcon": os.path.join(alice.live_icons, "A.png"),
    "cachedEntitlement": "TOKEN",
    "hasCompletedOnboarding": True,
    "SUEnableAutomaticChecks": True,
}))
bob.restore_plist(plist("dd_b.plist", {"cachedEntitlement": "BOB", "hasCompletedOnboarding": False, "previewWidth": 1}),
                  os.path.join(tmp, "dd_out.plist"))
repo = json.load(open(alice.prefs))
out = plistlib.load(open(os.path.join(tmp, "dd_out.plist"), "rb"))
check(["customIcon", "previewWidth", "profiles", "widgets"], sorted(repo), "dockdoor: repo holds only shared keys")
check({"$json": {"name": "work", "dock": ["@HOME@/Apps/X.app"]}}, repo["profiles"], "dockdoor: JSON string readable in repo, home rewritten")
check([{"$json": [1, {"a": "b"}]}, "plain", "{not json"], repo["widgets"], "dockdoor: list items expanded, non-JSON kept")
check("@ICONS@/A.png", repo["customIcon"], "dockdoor: icon path made portable")
check(True, os.path.isfile(os.path.join(alice.repo_icons, "A.png")), "dockdoor: icon copied into the repo")
check({"name": "work", "dock": ["/Users/bob/Apps/X.app"]}, json.loads(out["profiles"]), "dockdoor: JSON folds back to a string")
check(os.path.join(bob.live_icons, "A.png"), out["customIcon"], "dockdoor: icon path points at this Mac")
check(300, out["previewWidth"], "dockdoor: restore applies shared settings")
check("BOB", out["cachedEntitlement"], "dockdoor: license kept from live")
check(False, out["hasCompletedOnboarding"], "dockdoor: onboarding kept from live")
refused(alice, {"x": b"\x00"}, "dockdoor: binary data refused")
refused(alice, {"k": "license_key=1"}, "dockdoor: leaked license field refused")

sys.exit(failed)
