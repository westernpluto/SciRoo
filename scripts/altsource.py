#!/usr/bin/env python3
"""Writes the AltStore / SideStore source (altsource.json) for SciRoo.

One source, two apps, like AltStore's own betas:
  - "SciRoo"            full releases (dev.sciroo.SciRoo), with their version history
  - "SciRoo (Testing)"  a build of every push (dev.sciroo.SciRoo.testing), latest only

Each run updates the entry for the IPA it's given and keeps the other app's entry from the
current source (--previous). The version, build, bundle id and minimum iOS are read from the IPA
itself, so the source always matches what AltStore verifies after downloading.

    scripts/altsource.py --ipa SciRoo.ipa --channel stable --repo owner/SciRoo --tag v1.0.1 \
        [--previous altsource.json] [--notes "What's new"] [--screenshot file:1398x2034 ...] \
        --out altsource.json
    scripts/altsource.py --ipa SciRoo-Testing.ipa --channel testing --repo owner/SciRoo \
        --tag testing [--previous altsource.json] --out altsource.json
"""
import argparse, datetime, json, os, plistlib, re, sys, zipfile

STABLE_ID = "dev.sciroo.SciRoo"
TINT = "#C2397E"
TESTING_TINT = "#E07A14"

parser = argparse.ArgumentParser()
parser.add_argument("--ipa", required=True)
parser.add_argument("--channel", choices=["stable", "testing"], required=True)
parser.add_argument("--repo", required=True, help="owner/name on GitHub")
parser.add_argument("--tag", required=True, help="release tag that hosts the IPA (v1.0.1, or testing)")
parser.add_argument("--previous", help="the current altsource.json, if any")
parser.add_argument("--notes", default="", help="what's new in this version")
parser.add_argument("--screenshot", action="append", default=[], help="file:WIDTHxHEIGHT, attached to the same release")
parser.add_argument("--commit", default="", help="commit the build is from (testing)")
parser.add_argument("--out", required=True)
args = parser.parse_args()

with zipfile.ZipFile(args.ipa) as ipa:
    plist_name = next(n for n in ipa.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    info = plistlib.loads(ipa.read(plist_name))
version = info["CFBundleShortVersionString"]
build = info["CFBundleVersion"]
bundle_id = info["CFBundleIdentifier"]
min_os = info.get("MinimumOSVersion", "27.1")

if args.channel == "stable" and args.tag.lstrip("v") != version:
    sys.exit(f"IPA version {version} doesn't match tag {args.tag}: AltStore would reject the download")

owner = args.repo.split("/")[0]
base = f"https://github.com/{args.repo}/releases/download/{args.tag}"
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
testing = args.channel == "testing"

notes = args.notes.strip()
if not notes:
    notes = f"Testing build {version} ({build})" + (f" from {args.commit[:7]}" if args.commit else "") if testing \
        else f"SciRoo {version}"

entry = {
    "version": version,
    "buildVersion": build,
    "date": now,
    "localizedDescription": notes,
    "downloadURL": f"{base}/{os.path.basename(args.ipa)}",
    "size": os.path.getsize(args.ipa),
    "minOSVersion": min_os,
}

previous = {}
if args.previous and os.path.exists(args.previous):
    try:
        previous = json.load(open(args.previous))
    except (ValueError, OSError) as error:
        print(f"ignoring previous source: {error}", file=sys.stderr)
old_apps = {a.get("bundleIdentifier"): a for a in previous.get("apps", []) if isinstance(a, dict)}
old_app = old_apps.get(bundle_id, {})

# releases keep their history (each release hosts its own IPA); the testing build replaces the
# last one, whose IPA is gone with the rolling release
versions = [entry]
if not testing:
    versions += [v for v in old_app.get("versions", []) if (v.get("version"), v.get("buildVersion")) != (version, build)]
versions = versions[:25]

screenshots = []
for spec in args.screenshot:
    file, _, size = spec.partition(":")
    width, _, height = size.partition("x")
    screenshots.append({"imageURL": f"{base}/{os.path.basename(file)}", "width": int(width), "height": int(height)})
def iphone_shots(app_entry):
    shots = app_entry.get("screenshots") if isinstance(app_entry, dict) else None
    return shots.get("iphone", []) if isinstance(shots, dict) else []

if not screenshots:  # keep what the entry had (testing builds borrow the release's)
    screenshots = iphone_shots(old_app) or (iphone_shots(old_apps.get(STABLE_ID)) if testing else [])

description = (
    "A native anime player built for iPhone Duo, ported from ani-cli's scrapers. "
    "Home page, categories and genres, search across HiAnime and Miruro combined into one "
    "catalog, automatic fallback between sources, resume, AniSkip, subtitles, Picture in "
    "Picture, and two-pane layouts on either side of the fold."
)

app = {
    "name": "SciRoo (Testing)" if testing else "SciRoo",
    "bundleIdentifier": bundle_id,
    "developerName": owner,
    "subtitle": "The latest build, before it's released." if testing else "Anime, made for iPhone Duo.",
    "localizedDescription": (
        "Testing builds of SciRoo, published after every change. Installs next to the release "
        "(its own app, \"SciRoo β\", with separate history), so you can try changes early.\n\n"
        + description) if testing else description,
    "iconURL": f"{base}/{'icon-testing.png' if testing else 'icon.png'}",
    "tintColor": TESTING_TINT if testing else TINT,
    "category": "entertainment",
    "beta": testing,
    "screenshots": {"iphone": screenshots},
    "screenshotURLs": [s["imageURL"] for s in screenshots],
    "versions": versions,
    "appPermissions": {"entitlements": [], "privacy": {}},
    # AltStore 1.x / older SideStore read these
    "version": version,
    "versionDate": now,
    "versionDescription": notes,
    "downloadURL": entry["downloadURL"],
    "size": entry["size"],
}

old_apps[bundle_id] = app
# release first, then testing, then anything else the source had
apps = sorted(old_apps.values(), key=lambda a: (a.get("bundleIdentifier") != STABLE_ID, a.get("bundleIdentifier", "")))
stable = next((a for a in apps if a.get("bundleIdentifier") == STABLE_ID), app)

source = {
    "name": "SciRoo",
    "identifier": f"{STABLE_ID}.source",
    "subtitle": "Anime, made for iPhone Duo.",
    "description": description + "\n\nSciRoo is the release; SciRoo (Testing) is a build of every change.",
    "iconURL": stable.get("iconURL", app["iconURL"]),
    "website": f"https://github.com/{args.repo}",
    "tintColor": TINT,
    "featuredApps": [a["bundleIdentifier"] for a in apps],
    "apps": apps,
    "news": previous.get("news", []),
}

with open(args.out, "w") as out:
    json.dump(source, out, indent=2, ensure_ascii=False)
    out.write("\n")
print(f"{args.out}: {app['name']} {version} ({build}); apps: " + ", ".join(f"{a['name']} {a.get('version')}" for a in apps))
