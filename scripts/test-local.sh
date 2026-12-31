#!/usr/bin/env bash
# SciRoo's core (scrapers, combining sources, caches, parsers) tested with SwiftPM: no Xcode or
# simulator needed, on Linux or macOS. The app's UI and player are tested in Xcode (scripts/ship.sh).
#
#   scripts/test-local.sh                 unit tests (offline, about a second)
#   scripts/test-local.sh --live          plus the live suites against the real sites
#                                         (report in .build/live-report/report.md)
#   scripts/test-local.sh --equivalence   the fast parsers against the regex versions they
#                                         replaced, on full-size pages saved from the sites
#   scripts/test-local.sh --bench         parser timings on those pages (optimized build)
#
# Pages are saved to .build/pages the first time (SCIROO_PAGES to use another folder).
set -euo pipefail
cd "$(dirname "$0")/.."

SWIFT="${SWIFT:-$(command -v swift || echo /opt/swift/usr/bin/swift)}"
PAGES="${SCIROO_PAGES:-$PWD/.build/pages}"
UA="Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.1 Mobile/15E148 Safari/604.1"

# Foundation's URLSession on Linux reads its CA bundle from this variable (needed behind a
# TLS-inspecting proxy; harmless elsewhere)
if [ -n "${SSL_CERT_FILE:-}" ] && [ -z "${URLSessionCertificateAuthorityInfoFile:-}" ]; then
  export URLSessionCertificateAuthorityInfoFile="$SSL_CERT_FILE"
fi

fetch_pages() {
  [ -f "$PAGES/hianime-home.html" ] && return
  mkdir -p "$PAGES"
  echo "Saving pages to $PAGES"
  get() { curl -sSL -A "$UA" -o "$PAGES/$1" "${@:2}"; }
  get hianime-home.html https://hianime.fm/home
  get hianime-popular.html https://hianime.fm/most-popular
  get hianime-search.html "https://hianime.fm/search?keyword=one%20piece"
  get hianime-episodes-onepiece.json https://hianime.fm/api/theme/episode/list/1
  get hianime-episodes-frieren.json https://hianime.fm/api/theme/episode/list/481
  get hianime-servers.json "https://hianime.fm/api/theme/episode/servers?episodeId=9227"
  get zoko-embed.html -e https://hianime.fm/ https://zokoanime.video/stream/mal/52991/1/sub
  get heaven-search.html "https://animeheaven.me/search.php?s=one%20piece"
  get heaven-show.html "https://animeheaven.me/anime.php?ak2gr"
  get gg-search.html "https://www.animegg.org/search/?q=one%20piece"
  # the embed's playlist and subtitles (its config is base64, XORed with ani-cli's key)
  python3 -I - "$PAGES" <<'PY'
import base64, json, re, subprocess, sys
folder = sys.argv[1]
html = open(f"{folder}/zoko-embed.html").read()
blob = re.search(r'window\.__P\s*=\s*"([^"]*)"', html).group(1).replace("-", "+").replace("_", "/")
data = base64.b64decode(blob + "=" * (-len(blob) % 4)); key = b"otaku-embed-v1"
config = json.loads(bytes(b ^ key[i % len(key)] for i, b in enumerate(data)))
def strings(node):
    if isinstance(node, dict):
        for value in node.values(): yield from strings(value)
    elif isinstance(node, list):
        for value in node: yield from strings(value)
    elif isinstance(node, str): yield node
urls = [s for s in strings(config) if s.startswith("http")]
master = next((u for u in urls if ".m3u8" in u), None)
subs = next((u for u in urls if "/subs/" in u or u.endswith(".vtt")), None)
for name, url in (("master.m3u8", master), ("subs.vtt", subs)):
    if url:
        subprocess.run(["curl", "-sSL", "-e", "https://zokoanime.video/", "-o", f"{folder}/{name}", url])
PY
}

case "${1:-}" in
  "")
    "$SWIFT" test ;;
  --live)
    mkdir -p .build/live-report
    SCIROO_LIVE=1 SCIROO_REPORT_DIR="$PWD/.build/live-report" "$SWIFT" test --filter Live || status=$?
    cat .build/live-report/report.md
    exit "${status:-0}" ;;
  --equivalence)
    fetch_pages
    SCIROO_PAGES="$PAGES" "$SWIFT" test --filter ParserEquivalence 2>&1 | grep -E "SCIROO-EQ|✘|Test run" ;;
  --bench)
    fetch_pages
    SCIROO_PAGES="$PAGES" "$SWIFT" test -c release -Xswiftc -enable-testing --filter ParserBenchmarks 2>&1 \
      | grep -E "SCIROO-BENCH|✘|error:" | sed 's/^SCIROO-BENCH //' ;;
  *)
    sed -n '2,13p' "$0"; exit 2 ;;
esac
