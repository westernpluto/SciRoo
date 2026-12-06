# AniCLI for iPhone Duo

A native SwiftUI port of [ani-cli](https://github.com/pystardust/ani-cli)'s scrapers,
built for iPhone Duo with iOS 27.1 and Xcode 27.

## What it does

- **Combined sources**: hianime (ani-cli 5.1) and Miruro (ani-cli 5.2, the one ani-cli uses now)
  work as one catalog. Search lists each show once (matched by MAL id, or by title including the
  romanized Japanese name), and episodes and playback come from your preferred source, with the
  other taking over when it doesn't answer or doesn't have the show. A show from one source is
  found on the other only when needed (one search, remembered). Any show with a MAL id can also
  play through the player hianime embeds, which is keyed by MAL id and episode number.
- **Home**: Continue Watching from your history, then hianime's home page: a spotlight carousel,
  Trending, Top Airing, Most Popular, Most Favorite, Latest Completed, Latest Episodes, New,
  Top Upcoming, the Top 10 (today / week / month) and genres, all with poster art.
- **Browse**: every listing (Top Airing, Most Popular, Movies, TV, OVAs, ONAs, Specials, Subbed,
  Dubbed …) and all ~90 genres as poster grids that keep loading as you scroll.
- **History**, like ani-cli's histfile, plus resume positions for each episode and "Resume Episode N".
- **Quality** picker (adaptive, 1080p, 720p, and so on), **subtitles** with an adjustable size,
  **AniSkip** "Skip Opening/Ending" buttons with optional auto-skip, autoplay of the next episode,
  **Picture in Picture**, and lock-screen controls.
- **Cloudflare**: desktop ani-cli setups use [curl-impersonate](https://github.com/lexiforest/curl-impersonate)
  so that Cloudflare sees a real browser's TLS and HTTP/2 fingerprint. On iOS, `URLSession` runs on
  Safari's own network stack, which is exactly what curl-impersonate's `safari270_ios` target copies,
  so the requests already *are* iOS Safari and no impersonation layer is needed. If the site still
  shows a challenge, "Verify in Browser" clears it once, and the clearance cookie is shared with the scraper.
- **Resilient to site moves**: hianime.at now redirects to hianime.fm. The app follows such a move
  once and remembers it, and Settings → Connection → Site lets you set the address by hand.
- **Fallbacks**: on hianime, if the ZokoAnime server fails it tries ZokoStream (its backup), and if
  a master playlist fails it tries the embed's `backup_src`. Miruro lists several servers per
  episode: the app checks them in parallel, plays the best quality, and moves to the next server
  if playback fails (or on "Try Another Server").

Home and Browse are two-pane split views: on the inner display the feed or listing sits on one
side of the fold and the show you pick opens on the other; on the outer display they collapse
into one stack. Poster grids keep an even number of columns, and in book pose they split into two
mirrored halves with the hinge in the gutter.

## Built for iPhone Duo

| iPhone Duo guidance | How the app follows it |
|---|---|
| Resize with the scene, use system containers | `TabView` plus a `NavigationSplitView` in each tab. The outer display shows one column; the inner display shows list and detail side by side, split 50/50 around the fold. |
| Vertical bars | Every toolbar item has an icon and a title. The Play action uses `.topBarPinnedTrailing` with `.visibilityPriority(.high)`. The audio menu uses `.axisBehavior(.verticalPreferred)`. Secondary actions are in the system `ToolbarOverflowMenu`. |
| Arrangement views | The player is an **overlay `ArrangementView`**. With the phone flat, the controls float over the video. Partly fold it like a laptop and the video moves to the top half with a full control panel (scrubber, transport, episode list) below. Fold it like a book and they sit side by side. The controls read `overlayArrangementZIndex` to switch between the two layouts. |
| Full-screen video | The player sets `.toolbarVerticalBehavior(.disabled)`, as Apple suggests for video players. |
| Reserved regions: the fold | The episode grid reads `GeometryProxy.reservedRegions(kind: .division, options: .includeInactive)`. On a device with a fold it always uses an even number of columns. In book pose it lays the grid out as two mirrored halves with the hinge in the gutter, and keeps the header in the leading half. |
| Reserved regions: cameras | The player's top bar reads `.occlusion` regions and moves only as far as it must: sideways for a corner camera, down for a centered one. |
| Multiple windows | Multiple scenes are on, so the inner display can show two windows. "Open in New Window" appears only when `supportsMultipleWindows` is true, which isn't the case on the outer display. |
| No device or screen checks | Layout uses only container geometry, size classes and reserved regions. The app never checks `userInterfaceIdiom` or the screen size. |

The deployment target is **iOS 27.1**, the first release with `ArrangementView`, `ReservedRegion`,
`toolbarVerticalBehavior` and `overlayArrangementZIndex`. The app is iPhone-only.

## Project layout

```
AniCLI/
  App/          AniApp (scenes, audio session), RootView (tabs)
  Provider/     HiAnime (+ home/category listings) and Miruro (ani-cli ports), Catalog,
                JS literal / HLS / WebVTT parsers, AniSkip
  Networking/   SafariHTTPClient (URLSession), site addresses, Cloudflare challenge sheet
  Stores/       HistoryStore (history + resume positions), preferences
  Views/        Search, History, Detail (fold-aware grid), Player (ArrangementView), Settings
AniCLITests/    Swift Testing suites for the scraper, HLS, WebVTT, AniSkip and history
```

The Xcode project uses folder-synchronized groups, so new files dropped into `AniCLI/` are
picked up automatically.

## Building

**On GitHub:** every push runs `.github/workflows/ios.yml` on the `xcode-27` runner. It:

1. selects the newest installed Xcode 27 (27.2 on the current image),
2. runs the unit tests on the **iPhone Duo** simulator,
3. launches the app on iPhone Duo and saves light and dark screenshots of both displays
   (outer and inner),
4. archives a Release build for devices and uploads `AniCLI-unsigned.ipa` as an artifact.

Pushing a `v*` tag also attaches the IPA to a GitHub release.

**Locally:** open `AniCLI.xcodeproj` in Xcode 27.1 or later, choose the iPhone Duo simulator,
and press Run. To run on a device, choose your team under Signing & Capabilities.

### Installing the IPA

The CI IPA is unsigned. Sideload it with a tool that signs it with your Apple ID, such as
AltStore, SideStore or Sideloadly, or re-sign it with your own certificate.

## Sources

ani-cli has scraped four sites. All four were checked on 2026-12-06:

| ani-cli | Site | Status | In the app |
|---|---|---|---|
| v4.x (until July 2026) | allanime (`allmanga.to`, later `mkissa.to`) | the API keys v4.15 decrypted with are gone from the site | no |
| v5.0 (August 2026) | `anidb.app` | every page redirects to an unrelated site | no |
| v5.1 (September 2026) | hianime (`hianime.at` → `hianime.fm`) | works end to end | yes |
| v5.2+ (25 November 2026) | Miruro (`miruro.cx`) | up; Cloudflare-checks datacenter IPs, so it couldn't be tested from CI | yes |

Miruro's page data is a JavaScript object literal; `Provider/JSLiteral.swift` parses it rather
than copying ani-cli's sed expressions, and `AniCLITests/MiruroTests.swift` checks the shapes
those expressions read.

## Notes

- The hianime scraper follows the ani-cli 5.1.x provider (search → episode list → ZokoAnime embed →
  `window.__P` blob, base64 + XOR `otaku-embed-v1` → HLS master + VTT subtitles). If hianime
  changes its markup, compare `Provider/HiAnime.swift` with the matching ani-cli release.
- `AniCLITests/LiveShapeTests.swift` holds trimmed responses captured from the live site on
  2026-12-06, so a failing test points at the step that changed.
- Upstream ani-cli moved from hianime to Miruro on 2026-11-25. hianime still worked end to end
  when this was written (search → episodes → servers → embed → 360/720/1080 playlist and English
  subtitles), but it may not stay up forever, which is why both are searched.
- This app hosts no content. It plays what the provider site serves. Respect the laws where you live.
