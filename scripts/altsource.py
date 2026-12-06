#!/usr/bin/env python3
"""Writes the AltStore / SideStore source (altsource.json) for a SciRoo release.

The app's version, build, bundle id and minimum iOS are read from the IPA itself, so the source
always matches what AltStore verifies after downloading. Versions from the previous release's
source are kept (newest first), so the source carries the app's history.

    scripts/altsource.py --ipa SciRoo.ipa --repo owner/SciRoo --tag v1.0.0 \
        [--previous previous.json] [--notes "What's new"] \
        [--screenshot screenshot-1.png:1398x2034 ...] --out altsource.json
"""
import argparse, datetime, json, os, plistlib, re, sys, zipfile

parser = argparse.ArgumentParser()
parser.add_argument("--ipa", required=True)
parser.add_argument("--repo", required=True, help="owner/name on GitHub")
parser.add_argument("--tag", required=True, help="release tag, e.g. v1.0.0")
parser.add_argument("--previous", help="the previous release's altsource.json, if any")
parser.add_argument("--notes", default="", help="release notes for this version")
parser.add_argument("--screenshot", action="append", default=[], help="file:WIDTHxHEIGHT, attached to the release")
parser.add_argument("--out", required=True)
args = parser.parse_args()

# what's inside the IPA
with zipfile.ZipFile(args.ipa) as ipa:
    plist_name = next(n for n in ipa.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    info = plistlib.loads(ipa.read(plist_name))
version = info["CFBundleShortVersionString"]
build = info["CFBundleVersion"]
bundle_id = info["CFBundleIdentifier"]
min_os = info.get("MinimumOSVersion", "27.1")
name = info.get("CFBundleDisplayName") or info.get("CFBundleName") or "SciRoo"

tag_version = args.tag.lstrip("v")
if tag_version != version:
    sys.exit(f"IPA version {version} doesn't match tag {args.tag}: AltStore would reject the download")

owner = args.repo.split("/")[0]
base = f"https://github.com/{args.repo}/releases/download/{args.tag}"
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
tint = "#C2397E"

entry = {
    "version": version,
    "buildVersion": build,
    "date": now,
    "localizedDescription": args.notes.strip() or f"{name} {version}",
    "downloadURL": f"{base}/{os.path.basename(args.ipa)}",
    "size": os.path.getsize(args.ipa),
    "minOSVersion": min_os,
}

versions = [entry]
if args.previous and os.path.exists(args.previous):
    try:
        old = json.load(open(args.previous))
        old_app = next((a for a in old.get("apps", []) if a.get("bundleIdentifier") == bundle_id), None)
        for v in (old_app or {}).get("versions", []):
            if (v.get("version"), v.get("buildVersion")) != (version, build):
                versions.append(v)
    except (ValueError, OSError) as error:
        print(f"ignoring previous source: {error}", file=sys.stderr)
versions = versions[:25]

screenshots = []
for spec in args.screenshot:
    file, _, size = spec.partition(":")
    width, _, height = size.partition("x")
    screenshots.append({"imageURL": f"{base}/{os.path.basename(file)}", "width": int(width), "height": int(height)})

description = (
    "A native anime player built for iPhone Duo, ported from ani-cli's scrapers. "
    "Home page, categories and genres, search across HiAnime and Miruro combined into one "
    "catalog, automatic fallback between sources, resume, AniSkip, subtitles, Picture in "
    "Picture, and two-pane layouts on either side of the fold."
)

app = {
    "name": name,
    "bundleIdentifier": bundle_id,
    "developerName": owner,
    "subtitle": "Anime, made for iPhone Duo.",
    "localizedDescription": description,
    "iconURL": f"{base}/icon.png",
    "tintColor": tint,
    "category": "entertainment",
    "screenshots": {"iphone": screenshots},
    "screenshotURLs": [s["imageURL"] for s in screenshots],
    "versions": versions,
    "appPermissions": {"entitlements": [], "privacy": {}},
    # AltStore 1.x / older SideStore read these
    "version": version,
    "versionDate": now,
    "versionDescription": entry["localizedDescription"],
    "downloadURL": entry["downloadURL"],
    "size": entry["size"],
}

source = {
    "name": name,
    "identifier": f"{bundle_id}.source",
    "subtitle": "Anime, made for iPhone Duo.",
    "description": description,
    "iconURL": f"{base}/icon.png",
    "website": f"https://github.com/{args.repo}",
    "tintColor": tint,
    "featuredApps": [bundle_id],
    "apps": [app],
    "news": [],
}

with open(args.out, "w") as out:
    json.dump(source, out, indent=2, ensure_ascii=False)
    out.write("\n")
print(f"{args.out}: {name} {version} ({build}), {len(versions)} version(s), {entry['size']} bytes")
