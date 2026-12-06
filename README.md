# AniCLI for iPhone Duo

A native SwiftUI port of [ani-cli](https://github.com/pystardust/ani-cli)'s hianime scraper,
built for iPhone Duo with iOS 27.1 and Xcode 27.

## What it does

- **Search** hianime, browse episodes and play them with AVPlayer (sub or dub).
- **History**, like ani-cli's histfile, plus resume positions for each episode and "Resume Episode N".
- **Quality** picker (adaptive, 1080p, 720p, and so on), **subtitles** with an adjustable size,
  **AniSkip** "Skip Opening/Ending" buttons with optional auto-skip, autoplay of the next episode,
  **Picture in Picture**, and lock-screen controls.
- **Cloudflare**: on iOS, `URLSession` runs on Safari's own TLS/HTTP2 stack, so the requests already
  look like Safari and curl-impersonate isn't needed. If the site still shows a challenge,
  "Verify in Browser" lets you clear it once. The clearance cookie is then shared with the scraper.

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
  Provider/     HiAnime (ani-cli port), HLS master parser, WebVTT, AniSkip, scraping helpers
  Networking/   SafariHTTPClient (URLSession), Cloudflare challenge sheet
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
3. launches the app on iPhone Duo and saves light and dark screenshots,
4. archives a Release build for devices and uploads `AniCLI-unsigned.ipa` as an artifact.

Pushing a `v*` tag also attaches the IPA to a GitHub release.

**Locally:** open `AniCLI.xcodeproj` in Xcode 27.1 or later, choose the iPhone Duo simulator,
and press Run. To run on a device, choose your team under Signing & Capabilities.

### Installing the IPA

The CI IPA is unsigned. Sideload it with a tool that signs it with your Apple ID, such as
AltStore, SideStore or Sideloadly, or re-sign it with your own certificate.

## Notes

- The scraper follows the ani-cli 5.1.x hianime provider (search → episode list → ZokoAnime embed →
  `window.__P` blob, base64 + XOR `otaku-embed-v1` → HLS master + VTT subtitles). If hianime
  changes its markup, compare `Provider/HiAnime.swift` with the matching ani-cli release.
- This app hosts no content. It plays what the provider site serves. Respect the laws where you live.
