#!/usr/bin/env bash
# SciRoo's tests, builds and releases, all on this Mac (GitHub only hosts the results).
#
#   scripts/ship.sh                      test and build what's committed, push it, and publish it as
#                                        SciRoo (Testing) for AltStore and SideStore
#   scripts/ship.sh check                the same tests and build, nothing pushed or published
#                                        (what isn't committed yet is included)
#   scripts/ship.sh release 1.0.1 "What's new"
#                                        a full SciRoo release; add --screenshots for fresh ones
#   scripts/ship.sh mac                  only the Mac app, into build/mac (nothing published)
#   scripts/ship.sh screenshots          the app folded, light and dark (build/shots)
#   scripts/ship.sh e2e                  the live suites, layout snapshots and UI tour against the
#                                        real sites, about 35 minutes (build/report/summary.md)
#
# The core tests go first (some time how fast things are), then the simulator tests, the IPA and the
# Mac app side by side. If any of them fails, nothing is pushed or published. Logs are in build/logs. The tests use an iPhone Duo simulator
# of their own ("SciRoo Tests"), made the first time and shut down afterwards.
#
# Needs Xcode 27.1 or later with its iOS simulator, and `gh` signed in to push and publish.
set -euo pipefail
cd "$(dirname "$0")/.."

PROJECT=SciRoo.xcodeproj
SCHEME=SciRoo
BUNDLE_ID=dev.sciroo.SciRoo
SIMULATOR="SciRoo Tests"
OUT="$PWD/build"
LOGS="$OUT/logs"
# no code index: nothing here needs it
FAST=(COMPILER_INDEX_STORE_ENABLE=NO)
REPO="$(git remote get-url origin | sed -E 's#^(https://[^/]*github\.com/|git@github\.com:)##; s#\.git$##')"

say() { printf '\033[1m%s\033[0m\n' "$*"; }
die() { printf '\033[31m%s\033[0m\n' "$*" >&2; exit 1; }

# MARK: One at a time

UDID=""
LOCKED=no
finish() {
  local status=$?
  trap - EXIT
  local running
  running="$(jobs -p)"
  [ -z "$running" ] || kill $running 2>/dev/null || true
  [ -z "$UDID" ] || xcrun simctl shutdown "$UDID" 2>/dev/null || true
  [ "$LOCKED" = no ] || rm -rf "$OUT/ship.lock"
  exit "$status"
}
trap finish EXIT
trap 'exit 130' INT TERM

lock() {
  mkdir -p "$LOGS"
  if ! mkdir "$OUT/ship.lock" 2>/dev/null; then
    local other
    other="$(cat "$OUT/ship.lock/pid" 2>/dev/null || true)"
    if [ -n "$other" ] && kill -0 "$other" 2>/dev/null; then die "Another ship.sh is running (process $other)."; fi
    rm -rf "$OUT/ship.lock" # left by one that was killed
    mkdir "$OUT/ship.lock"
  fi
  LOCKED=yes
  echo $$ > "$OUT/ship.lock/pid"
  # the Mac stays awake until this is done
  caffeinate -i -w $$ &
  disown
}

# MARK: Tests

# The simulator's id, made if there isn't one yet.
find_simulator() {
  local udid
  udid="$(xcrun simctl list devices available --json \
    | jq -r --arg name "$SIMULATOR" '[.devices[][] | select(.name == $name)] | first | .udid // empty')"
  [ -n "$udid" ] || udid="$(xcrun simctl create "$SIMULATOR" "iPhone Duo" 2>/dev/null)"
  echo "$udid"
}

boot_simulator() {
  UDID="$(find_simulator)"
  [ -n "$UDID" ] || die "No iPhone Duo simulator: install the iOS 27 simulator in Xcode → Settings → Components."
  xcrun simctl boot "$UDID" 2>/dev/null || true # booted already
}

core_tests() { scripts/test-local.sh > "$LOGS/core.log" 2>&1; }

# build_for_testing SCHEME LOG
build_for_testing() {
  xcodebuild build-for-testing -project "$PROJECT" -scheme "$1" -destination "id=$UDID" \
    -derivedDataPath "$OUT/DerivedData" "${FAST[@]}" CODE_SIGNING_ALLOWED=NO > "$2" 2>&1
}

simulator_tests() {
  build_for_testing "$SCHEME" "$LOGS/test-build.log" || return 1
  xcrun simctl bootstatus "$UDID" -b > /dev/null
  rm -rf "$OUT/TestResults.xcresult"
  # on the booted simulator itself: parallel testing would clone it first, which is slow
  xcodebuild test-without-building -project "$PROJECT" -scheme "$SCHEME" -destination "id=$UDID" \
    -derivedDataPath "$OUT/DerivedData" -parallel-testing-enabled NO \
    -resultBundlePath "$OUT/TestResults.xcresult" > "$LOGS/test.log" 2>&1
}

# MARK: The IPA

# archive CHANNEL VERSION BUILD → build/SciRoo.ipa or build/SciRoo-Testing.ipa
archive() {
  local channel=$1 version=$2 build=$3 ipa="$OUT/SciRoo.ipa"
  local variant=(PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID")
  if [ "$channel" = testing ]; then
    # its own app: installs next to the release, amber icon, "SciRoo β"
    ipa="$OUT/SciRoo-Testing.ipa"
    variant=(PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID.testing" "INFOPLIST_KEY_CFBundleDisplayName=SciRoo β"
             ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon-Testing)
  fi
  rm -rf "$OUT/SciRoo.xcarchive" "$OUT/Payload" "$ipa"
  # dwarf: no dSYM (nobody symbolicates these builds). Its own DerivedData: the tests build at
  # the same time, and Xcode locks the folder
  xcodebuild archive "${variant[@]}" -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
    -destination "generic/platform=iOS" -archivePath "$OUT/SciRoo.xcarchive" \
    -derivedDataPath "$OUT/DerivedData-archive" MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" \
    "${FAST[@]}" DEBUG_INFORMATION_FORMAT=dwarf \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" > "$LOGS/archive.log" 2>&1 || return 1
  mkdir "$OUT/Payload"
  cp -R "$OUT/SciRoo.xcarchive/Products/Applications/SciRoo.app" "$OUT/Payload/"
  (cd "$OUT" && zip -qry "$ipa" Payload) || return 1
  # what AltStore checks after downloading: it has to be what the source says
  local info="$OUT/Payload/SciRoo.app/Info.plist"
  [ "$(plist "$info" CFBundleShortVersionString)" = "$version" ] && [ "$(plist "$info" CFBundleVersion)" = "$build" ] \
    && [ "$(plist "$info" CFBundleIdentifier)" = "${variant[0]#*=}" ] \
    || { echo "error: the app's version or id isn't what was asked for" >> "$LOGS/archive.log"; return 1; }
  rm -rf "$OUT/Payload"
}

# MARK: The Mac app

# mac_app CHANNEL VERSION BUILD → build/mac/SciRoo.app and build/SciRoo-Mac.zip, or the testing ones.
# Signed only so that it runs ("ad hoc"): a copy that's been downloaded has to be allowed once in
# System Settings → Privacy & Security.
mac_app() {
  local channel=$1 version=$2 build=$3 name=SciRoo zip="$OUT/SciRoo-Mac.zip" id="$BUNDLE_ID"
  local variant=()
  if [ "$channel" = testing ]; then
    name="SciRoo β" zip="$OUT/SciRoo-Testing-Mac.zip" id="$BUNDLE_ID.testing"
    variant=("INFOPLIST_KEY_CFBundleDisplayName=SciRoo β" ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon-Testing)
  fi
  rm -rf "$OUT/mac" "$zip"
  xcodebuild build PRODUCT_BUNDLE_IDENTIFIER="$id" ${variant[@]+"${variant[@]}"} -project "$PROJECT" -scheme "$SCHEME" \
    -configuration Release -destination "generic/platform=macOS" -derivedDataPath "$OUT/DerivedData-mac" ARCHS=arm64 \
    MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" "${FAST[@]}" DEBUG_INFORMATION_FORMAT=dwarf \
    CLANG_COVERAGE_MAPPING=NO CLANG_ENABLE_CODE_COVERAGE=NO CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO > "$LOGS/mac.log" 2>&1 || return 1
  mkdir "$OUT/mac"
  local app="$OUT/mac/$name.app"
  ditto "$OUT/DerivedData-mac/Build/Products/Release/SciRoo.app" "$app"
  # (the scheme measures what its tests cover, and outside an archive builds the app for that too)
  { codesign --verify --strict --deep "$app" && ! otool -l "$app/Contents/MacOS/SciRoo" | grep -q __llvm_prf \
      && [ "$(plist "$app/Contents/Info.plist" CFBundleShortVersionString)" = "$version" ] \
      && [ "$(plist "$app/Contents/Info.plist" CFBundleVersion)" = "$build" ] \
      && [ "$(plist "$app/Contents/Info.plist" CFBundleIdentifier)" = "$id" ] \
      && ditto -c -k --keepParent "$app" "$zip"; } >> "$LOGS/mac.log" 2>&1 \
    || { echo "error: the Mac app's signature, version or id isn't what was asked for, or it's built for measuring tests" >> "$LOGS/mac.log"; return 1; }
}

plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1"; }

# MARK: All of it, side by side

# failed NAME LOG...: what went wrong, from the logs
failed() {
  local name=$1 log
  shift
  printf '\033[31m✘ %s\033[0m\n' "$name"
  for log in "$@"; do
    [ -f "$log" ] || continue
    sed $'s/\x1b\\[[0-9;]*m//g' "$log" | grep -E "error:|✘|failed:" | sort -u | head -15 || true
    echo "  ($log)"
  done
}

passed() { # NAME LOG
  echo "✔ $1$(sed -n 's/.*Test run with \([0-9]* tests\).*passed.*/: \1/p' "$2" 2>/dev/null | tail -1)"
}

# test_and_build CHANNEL VERSION BUILD
test_and_build() {
  local sim ipa mac ok=yes started=$SECONDS
  rm -f "$LOGS"/{core,test-build,test,archive,mac}.log
  say "Testing and building SciRoo $2 ($3, $1)…"
  # a few seconds, and on their own: with three builds going, those that time things come out slow
  if core_tests; then passed "Core tests" "$LOGS/core.log"; else failed "Core tests" "$LOGS/core.log"; ok=no; fi
  boot_simulator
  simulator_tests & sim=$!
  archive "$@" & ipa=$!
  mac_app "$@" & mac=$!
  if wait $sim; then passed "iPhone Duo tests" "$LOGS/test.log"
  else failed "iPhone Duo tests" "$LOGS/test-build.log" "$LOGS/test.log"; ok=no; fi
  if wait $ipa; then echo "✔ IPA: $(du -h "$OUT"/SciRoo*.ipa | sort -k2 | awk '{print $2 " (" $1 ")"}' | sed "s#$OUT/##" | paste -sd ' ' -)"
  else failed "IPA" "$LOGS/archive.log"; ok=no; fi
  if wait $mac; then echo "✔ Mac app: $(du -h "$OUT"/SciRoo*-Mac.zip | awk '{print $2 " (" $1 ")"}' | sed "s#$OUT/##" | paste -sd ' ' -)"
  else failed "Mac app" "$LOGS/mac.log"; ok=no; fi
  echo "  $((SECONDS - started)) seconds"
  [ "$ok" = yes ]
}

# MARK: Publishing

SOURCE_URL="https://github.com/$REPO/releases/latest/download/altsource.json"

# What's published now: the release the AltStore source lives on, and the source itself.
LATEST=""
read_published() {
  gh auth status > /dev/null 2>&1 || die "GitHub isn't signed in: run gh auth login."
  rm -f "$OUT/previous.json"
  LATEST="$(gh api "repos/$REPO/releases" --jq '[.[] | select(.draft or .prerelease | not)] | length')" \
    || die "Couldn't read the releases on GitHub."
  if [ "$LATEST" = 0 ]; then
    LATEST=""
    echo "No release yet: starting a new AltStore source."
    return
  fi
  LATEST="$(gh release view --repo "$REPO" --json tagName --jq .tagName)"
  # never carry on without it: the other app's entry and the version history are only there
  gh release download "$LATEST" --repo "$REPO" --pattern altsource.json --output "$OUT/previous.json" \
    || die "Couldn't download the current AltStore source from $LATEST."
}

# One more than any build published yet, on either channel: AltStore sees each as newer.
next_build() {
  { gh release list --repo "$REPO" --limit 100 --json tagName --jq '.[].tagName' | sed -n 's/^testing-\([0-9][0-9]*\)$/\1/p'
    [ ! -f "$OUT/previous.json" ] || jq -r '.apps[].versions[].buildVersion' "$OUT/previous.json"
    echo 0
  } | sort -n | tail -1 | awk '{ print $1 + 1 }'
}

base_version() { sed -n 's/.*MARKETING_VERSION = \([0-9.]*\);.*/\1/p' "$PROJECT/project.pbxproj" | head -1 | cut -d. -f1-2; }

# Only what's committed is published, and it has to stay put while it's built.
COMMIT=""
require_committed() {
  [ -z "$(git status --porcelain)" ] || die "Commit your changes first: what's published is what's committed."
  git symbolic-ref -q HEAD > /dev/null || die "Not on a branch."
  COMMIT="$(git rev-parse HEAD)"
}

push() {
  [ "$(git rev-parse HEAD)" = "$COMMIT" ] && [ -z "$(git status --porcelain)" ] \
    || die "The code changed while it was being built: nothing was published. Run this again."
  say "Pushing ${COMMIT:0:7}…"
  git push origin HEAD
}

# with_retries WHAT COMMAND...: GitHub's uploads fail now and then
with_retries() {
  local what=$1 attempt
  shift
  for attempt in 1 2 3; do
    "$@" && return 0
    [ "$attempt" = 3 ] || { echo "$what didn't take (attempt $attempt): trying again."; sleep $((attempt * 5)); }
  done
  die "$what failed."
}

create_testing_release() { # TAG BUILD
  local files=("$OUT/SciRoo-Testing.ipa" "$OUT/SciRoo-Testing-Mac.zip" "$OUT/icon-testing.png" "$OUT/altsource.json")
  gh release create "$1" "${files[@]}" --repo "$REPO" --target "$COMMIT" --prerelease --latest=false \
    --title "SciRoo (Testing) build $2" \
    --notes "Testing build from ${COMMIT:0:7}. Installs next to the release as \"SciRoo β\". For a Mac: SciRoo-Testing-Mac.zip." && return 0
  # a try that failed halfway can leave the release behind: its files go up again
  gh release view "$1" --repo "$REPO" > /dev/null 2>&1 \
    && gh release upload "$1" "${files[@]}" --repo "$REPO" --clobber
}

publish_testing() { # BUILD
  local tag="testing-$1" old stale
  say "Publishing SciRoo (Testing) build $1…"
  cp SciRoo/Assets.xcassets/AppIcon-Testing.appiconset/AppIcon-Testing.png "$OUT/icon-testing.png"
  python3 scripts/altsource.py --ipa "$OUT/SciRoo-Testing.ipa" --channel testing --repo "$REPO" --tag "$tag" \
    --previous "$OUT/previous.json" --commit "$COMMIT" --out "$OUT/altsource.json"
  # a prerelease of its own each time, made fresh; then the source where AltStore reads it
  # (the latest release), now that the build is there
  with_retries "Publishing $tag" create_testing_release "$tag" "$1"
  [ -z "$LATEST" ] || with_retries "Updating the AltStore source" \
    gh release upload "$LATEST" "$OUT/altsource.json" --repo "$REPO" --clobber

  # the last three testing builds are kept
  old="$(gh release list --repo "$REPO" --limit 100 --json tagName --jq '.[].tagName' \
    | { grep -E '^testing-[0-9]+$' || true; } | sort -t- -k2 -nr | tail -n +4)" || old=""
  for stale in $old; do
    gh release delete "$stale" --repo "$REPO" --yes --cleanup-tag && echo "Removed the old build $stale." \
      || echo "Couldn't remove the old build $stale (left as it is)."
  done
}

publish_release() { # VERSION NOTES
  local tag="v$1" notes=$2 shots=() n=1 appearance
  say "Publishing SciRoo $1…"
  cp SciRoo/Assets.xcassets/AppIcon.appiconset/AppIcon.png "$OUT/icon.png"
  local files=("$OUT/SciRoo.ipa" "$OUT/SciRoo-Mac.zip" "$OUT/altsource.json" "$OUT/icon.png")
  # fresh screenshots if they were taken; otherwise the source keeps the ones it lists
  if [ "$SCREENSHOTS" = yes ]; then
    for appearance in light dark; do
      cp "$OUT/shots/iphone-duo-outer-$appearance.png" "$OUT/screenshot-$n.png"
      shots+=(--screenshot "$OUT/screenshot-$n.png:1398x2034")
      files+=("$OUT/screenshot-$n.png")
      n=$((n + 1))
    done
  fi
  python3 scripts/altsource.py --ipa "$OUT/SciRoo.ipa" --channel stable --repo "$REPO" --tag "$tag" \
    --previous "$OUT/previous.json" --notes "$notes" ${shots[@]+"${shots[@]}"} --out "$OUT/altsource.json"
  gh release create "$tag" "${files[@]}" --repo "$REPO" --target "$COMMIT" --title "SciRoo $1" \
    --notes "${notes:-SciRoo $1}" --latest
}

# MARK: Screenshots

take_screenshots() {
  local app="$OUT/DerivedData/Build/Products/Debug-iphonesimulator/SciRoo.app" outer appearance
  say "Taking screenshots…"
  mkdir -p "$OUT/shots"
  xcrun simctl bootstatus "$UDID" -b > /dev/null
  xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 || true
  xcrun simctl install "$UDID" "$app"
  # iPhone Duo has two displays; it boots folded, so the app is on the outer one ("LCD").
  # simctl names them when no display is given.
  outer="$(xcrun simctl io "$UDID" screenshot "$OUT/shots/probe.png" 2>&1 \
    | sed -n 's/.*--display=\([0-9][0-9]*\)[[:space:]]*LCD\([^A-Za-z0-9-].*\)*$/\1/p' | head -1 || true)"
  rm -f "$OUT/shots/probe.png"
  for appearance in light dark; do
    xcrun simctl ui "$UDID" appearance "$appearance" || true
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
    xcrun simctl launch "$UDID" "$BUNDLE_ID" > /dev/null
    sleep 8
    xcrun simctl io "$UDID" screenshot ${outer:+--display="$outer"} "$OUT/shots/iphone-duo-outer-$appearance.png" > /dev/null 2>&1
  done
  xcrun simctl ui "$UDID" appearance light || true
  # still running: it didn't crash on launch
  local services
  services="$(xcrun simctl spawn "$UDID" launchctl list)"
  grep -q "$BUNDLE_ID" <<< "$services" || die "SciRoo isn't running: it crashed after launching."
  echo "✔ Screenshots: build/shots"
}

# MARK: End to end

end_to_end() {
  local live=success ui=success
  rm -rf "$OUT/report" "$OUT/Live.xcresult" "$OUT/UI.xcresult" "$OUT/ui-export"
  mkdir -p "$OUT/report/snapshots"
  boot_simulator
  say "Building the app, its tests and its UI tests…"
  build_for_testing SciRooE2E "$LOGS/e2e-build.log" || { failed "Build" "$LOGS/e2e-build.log"; exit 1; }
  xcrun simctl bootstatus "$UDID" -b > /dev/null
  xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 || true

  local run=(xcodebuild test-without-building -project "$PROJECT" -scheme SciRooE2E -destination "id=$UDID"
             -derivedDataPath "$OUT/DerivedData" -parallel-testing-enabled NO)
  # one after the other: both drive the app on the one simulator
  say "Live suites and layout snapshots…"
  TEST_RUNNER_SCIROO_LIVE=1 TEST_RUNNER_SCIROO_REPORT_DIR="$OUT/report" TEST_RUNNER_SCIROO_SNAPSHOT_DIR="$OUT/report/snapshots" \
    "${run[@]}" -only-testing:SciRooTests -resultBundlePath "$OUT/Live.xcresult" > "$OUT/report/live.log" 2>&1 || live=failure
  say "UI tour and performance…"
  "${run[@]}" -only-testing:SciRooUITests -test-timeouts-enabled YES -default-test-execution-time-allowance 480 \
    -maximum-test-execution-time-allowance 900 -retry-tests-on-failure -test-iterations 2 \
    -resultBundlePath "$OUT/UI.xcresult" > "$OUT/report/ui.log" 2>&1 || ui=failure

  python3 scripts/e2e_report.py "$OUT" --live "$live" --ui "$ui"
  echo "The report: build/report/summary.md"
  [ "$live" = success ] && [ "$ui" = success ]
}

# MARK: What was asked for

COMMAND="${1:-testing}"
[ $# -eq 0 ] || shift
SCREENSHOTS=no
WORDS=()
for word in "$@"; do
  if [ "$word" = --screenshots ]; then SCREENSHOTS=yes; else WORDS+=("$word"); fi
done

case "$COMMAND" in
  testing)
    require_committed
    lock
    read_published
    BUILD="$(next_build)"
    test_and_build testing "$(base_version).$BUILD" "$BUILD" || die "Nothing was pushed or published."
    push
    publish_testing "$BUILD"
    say "Published SciRoo (Testing) $(base_version).$BUILD. AltStore source: $SOURCE_URL" ;;
  check)
    lock
    test_and_build testing "$(base_version).0" 0 || die "Something failed."
    say "All good. Nothing was pushed or published." ;;
  release)
    VERSION="${WORDS[0]:-}"
    VERSION="${VERSION#v}"
    [[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || die "Which version? For example: scripts/ship.sh release 1.0.1 \"What's new\""
    require_committed
    lock
    read_published
    ! gh release view "v$VERSION" --repo "$REPO" > /dev/null 2>&1 || die "SciRoo $VERSION is already released."
    test_and_build stable "$VERSION" "$(next_build)" || die "Nothing was pushed or published."
    [ "$SCREENSHOTS" = no ] || take_screenshots
    push
    publish_release "$VERSION" "${WORDS[1]:-}"
    say "Released SciRoo $VERSION. AltStore source: $SOURCE_URL" ;;
  mac)
    lock
    say "Building the Mac app…"
    mac_app stable "$(base_version).0" 0 || { failed "Mac app" "$LOGS/mac.log"; exit 1; }
    say "Built: build/mac/SciRoo.app" ;;
  screenshots)
    lock
    boot_simulator
    build_for_testing "$SCHEME" "$LOGS/test-build.log" || { failed "Build" "$LOGS/test-build.log"; exit 1; }
    take_screenshots ;;
  e2e)
    lock
    end_to_end ;;
  *)
    sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'
    exit 2 ;;
esac
