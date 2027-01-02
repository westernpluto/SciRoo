# SciRoo

Anime, made for iPhone Duo and the Mac: a native SwiftUI port of [ani-cli](https://github.com/pystardust/ani-cli)'s
scrapers, built with iOS 27.1 and Xcode 27.

## Install with AltStore or SideStore

Add this source in AltStore or SideStore (Sources → +):

```
https://github.com/westernpluto/SciRoo/releases/latest/download/altsource.json
```

The source lists two apps:

- **SciRoo**: full releases.
- **SciRoo (Testing)**: a build of the latest changes, before they're released. It's
  its own app ("SciRoo β", amber icon, separate history), so it installs next to the release.

## What it does

- **Combined sources**: hianime (ani-cli 5.1), Miruro (ani-cli 5.2, the one ani-cli uses now),
  AnimeHeaven and AnimeGG work as one catalog. Search lists each show once (matched by MAL id, or by title including the
  romanized Japanese name), and episodes and playback come from your preferred source, with the
  other taking over when it doesn't answer or doesn't have the show. A show from one source is
  found on the other only when needed (one search, remembered). Any show with a MAL id can also
  play through the player hianime embeds, which is keyed by MAL id and episode number.
- **Home**: what's trending across the top of the screen, its art dissolving into the page and from
  one show into the next (`HomeHero`); Continue Watching with the very episode's still, how much is
  left, and the next one once that's seen; then a few lists from AniList (the anime database, not a
  streaming site): Trending Now, Popular This Season, the Top 10 airing and what's coming next
  season, and a line of genres. The sites are only used to find and play a show: one from a list is
  found on them when it's opened.
- **Browse**: AniList's lists (Trending, This Season, Next Season, All-Time Popular, Top Rated,
  Movies) and its genres, each a coloured tile with a show from it (all their covers come in one
  request a day), opening poster grids that keep loading as you scroll, each narrowed to TV or
  movies from the toolbar.
- **Schedule**: what airs next and how long until it does, the week as a calendar has it, and each
  day's shows with their times; and any season's anime back to 1990. **Settings** are behind the
  gear in the same corner of every tab.
- **A show's page** has its episodes straight under its synopsis, and its other seasons, movies and
  specials a tap away beside them. What isn't in yet keeps its place in grey: nothing moves as it
  comes.
- **Downloads** for watching offline: the arrow by a show's episodes, a long press on one, or the
  player's ⋯ menu. They run one at a time, in the order asked for; Library → Downloads lists
  them by show with their size, speed and time left, and pauses, resumes or retries them.
  - HLS streams go through SciRoo's own downloader (`HLSDownloader`), not AVFoundation's,
    which asked for as many segments at once as it liked and gave up at the first "HTTP 429:
    too many requests". It fetches a few files at once, fewer (after a pause) when the
    server says to slow down and more while it keeps up; tries each file again after the
    server's `Retry-After` or a growing wait; fetches the stream again when its signed links
    expire; waits out a lost connection; and keeps every finished file, so a pause, a
    crash or a relaunch carries on where it stopped. It saves the chosen quality and audio
    (Sub: Japanese, Dub: English) as plain files, played offline through a small server
    on the phone's loopback address (`LocalStreamServer`; AVPlayer only opens HLS over HTTP).
  - Segments are saved as AVPlayer should have them (`TransportStream.prepared`): some hosts
    disguise them as pictures (a fake image in front), and some streams' audio timestamps
    wander off their frames (made from files that kept whole milliseconds, so segments join
    a few samples apart); AVPlayer follows the timestamps and the sound pops. Streams like
    that play through the same server, prepared the same way (`StreamRoute` looks at each
    stream once); the rest play straight from their host.
  - MP4s use a background URLSession, retried the same polite way, then other mirrors.
  - iOS is asked to let downloads finish in the background (a continued-processing task,
    whose progress iOS shows); if it ends that time, they carry on when SciRoo's
    open again. Each download keeps its subtitles and skip times, so it plays fully offline.
- **History**, like ani-cli's histfile, plus resume positions for each episode and "Resume Episode N".
- **Subtitles as their files say.** ASS (Miruro's, Crunchyroll's) is drawn by SciRoo's own
  renderer, written for the app on CoreText and CoreGraphics with no third-party code: every
  override tag (`\pos`, `\move`, `\t` animation, 3D turns about `\org`, slants, karaoke,
  fades, `\clip`/`\iclip`, vector drawings, blur), the four colours and their see-through-ness,
  outlines, shadows and boxes (per run, or one per line with `BorderStyle: 4`), fonts the file
  embeds, VSFilter's font sizing, the script's wrap styles (with kinsoku for CJK), lines making
  room for each other (either way, `Collisions: Reverse`), the legacy `Banner` and `Scroll`
  effects with their fades, vertical `@` fonts, right-to-left text (karaoke sweeping from the
  right), colour emoji, fallback fonts, `Kerning`, `YCbCr Matrix` colour correction, SSA's
  `[V4 Styles]`, v4++ margins and `Timer`, frame-synced to the picture. The size setting
  and the lift above on-screen controls reach dialogue only, and zoomed to fill, signs stay on
  what they translate while dialogue stays on screen. WebVTT and SRT
  keep their italics, colours and placement. A timing control (Earlier/Later) fixes a file
  that's off from its video.
- **Subtitles converted from ASS, put right** (`SubtitleTidying`). A source's WebVTT is often
  an ASS file with its tags stripped: a typeset scene (a game's status windows) becomes dozens
  of lines with no places, vector drawings among them as text ("m 0 0 l 75 0 75 6 0 6").
  Drawings are dropped, a line repeated over itself (a layer each for its glow and letters)
  shows once, and when more lines are up than fit (or one is a whole panel), the signs share one
  small block along the top, a row for each window, while the dialogue stays where it always is. Lines never cover
  each other or the player's controls (`SubtitlePlacer`).
- **The styled original wherever it is** (`Subtitles.styled`). That's for when there's nothing
  better: the ASS file a WebVTT track was converted from is usually listed by another server
  (Miruro's site plays one, its other servers list the conversion), so it's looked for first,
  on the source's other servers and then on Miruro, whatever source is playing. It's told by its
  lines: the same words, all the same time apart, by which it's moved when the videos start at
  different moments. Every sign then has its place, size and colours. Tracks picked by hand and
  downloads get theirs too, and a server whose own subtitles don't load uses another's.
- **Checked against libass.** `SciRooTests/Reference` holds scripts covering dialogue, signs,
  motion, karaoke, drawings and clips, wrapping, effects, layout and boxes, with frames libass
  drew of them (made by `scripts/ass_references.py`, in shared open-licence fonts). A test on the
  phone draws the same frames with SciRoo's renderer and fails if they part (ink within two
  pixels of libass's, colours close); the end-to-end run saves each pair side by side.
- **Quality** picker (adaptive, 1080p, 720p, and so on), **subtitles** with an adjustable size,
  **AniSkip** "Skip Opening/Ending" buttons with optional auto-skip, **Picture in Picture**, AirPlay,
  and lock-screen controls with the episode's still.
- **The player looks and feels like iOS's own**: its sizes, spacing and glass, level with the clock,
  play in the middle of the picture. Its menus are system menus made as they open (`PlayerMenus`):
  nothing that happens to the episode redraws one, and the controls stay up under it. While an
  episode loads, its still is where the picture will be, and dissolves into it.
- **Subtitles in picture in picture**: the window shows only what the player itself draws, so there
  SciRoo's lines are a track of the stream (`SubtitleTrackFile`, added by the phone's own server and
  timed by the stream's clock); back in the app they're drawn as they were made.
- **The time line** shows what's loaded, and the opening, ending and recap in colour with their
  names (`Chapter`); drag it and the picture there shows above your finger, ready before you touch
  it and exact once you rest, while the episode stays where it was until you let go.
- **Touches**: double-tap a side to skip ten seconds, and each tap after it adds ten more; hold for
  2×; pinch to fill the screen; lock the controls against stray touches. **Speed** from 0.5× to 2×
  carries over to the next episode, and a **sleep timer** pauses after a while or at the end of one.
- **Up next**: a card with the next episode comes over the ending. Tap it to go on, or close it to
  stay.
- **Episodes, from the player**: the picture makes room and plays on, subtitles and all, with the
  list under it (beside it on a wide screen; `EpisodesLayout`): stills, titles, how long or how much
  is left, from the one that's playing. A long show gets "Go to 901–1000". Tap the picture to go back.
- **It keeps playing** (`PlayerModel`, "Staying alive"): coming back to the app after a while, the
  stream's links are fetched again before you press Play and the phone's own server is checked; a
  stream that stops answering is moved on from in seconds, from the same place; with no network it
  waits for one; and a call, a change of network or iOS restarting its media services carries on.
- **Cloudflare**: desktop ani-cli setups use [curl-impersonate](https://github.com/lexiforest/curl-impersonate)
  so that Cloudflare sees a real browser's TLS and HTTP/2 fingerprint. On iOS, `URLSession` runs on
  Safari's own network stack, which is exactly what curl-impersonate's `safari270_ios` target copies,
  so the requests already *are* iOS Safari and no impersonation layer is needed. If the site still
  shows a challenge, "Verify in Browser" clears it once, and the clearance cookie is shared with the scraper.
- **Resilient to site moves**: hianime.at now redirects to hianime.fm. The app follows such a move
  once and remembers it, and Settings → Connection → Site lets you set the address by hand.
- **Show pages** with the synopsis and stats near the top (score, format, season, status,
  studio, genres, from AniList), the franchise's **seasons** in order with the current one
  marked (tap one to open it, no separate search), and its movies and specials. **Tapping an
  episode** opens a sheet with its still, a play button, its title, air date, runtime, rating and
  a short description, and Download.
- **Episode lists from the anime databases**, not the streaming sites: a show's episodes come
  from its entry in ani.zip (AniDB, TVDB and AniList, by MAL id), with titles, air dates and
  when the next one airs, so a source that's missing a stretch (AnimeHeaven has One Piece 1–130
  and 1033–1180, nothing between) or drops an episode doesn't shorten the list. The sources only
  provide streams: an episode a source doesn't have plays by its number from the MAL-keyed
  player or another source. Kept for twelve hours; a show the databases don't know falls back
  to the source's own list (with its gaps filled from other sources).
- **Fallbacks**: on hianime, if the ZokoAnime server fails it tries ZokoStream (its backup), and if
  a master playlist fails it tries the embed's `backup_src`. Miruro lists several servers per
  episode: the app checks them in parallel, plays the best quality, and moves to the next server
  if playback fails (or on "Try Another Server").

- **Fast**: the scrapers read pages with literal scans where they used to run regexes over
  hundreds of kilobytes (One Piece's 1,180-episode list parses in 4 ms instead of 104, the home
  page in 9 ms instead of 36), and once a show's MAL id is known (from its first play) its
  hianime episodes go straight to the player it embeds, skipping a request each time.
  Artwork is decoded off the main thread at the size it's shown (not the full banner)
  and kept in memory, so grids scroll smoothly and scrolling back shows art at once. Searches,
  episode lists and listings are kept for five minutes (pull to refresh asks again), so going
  back is instant and the sites see fewer requests. If the preferred source can't list a show,
  the others are asked at once rather than one after another. Playback writes history at most
  every 8 seconds.

## Built for iPhone Duo

Every page is laid out for each way the phone is held, with nothing left empty that could show something:

- **Closed**: pages start at the top of the screen. The system has its buttons down the side here, so a bar
  along the top would hold nothing but a title. Posters are three across, and rows hold whole cards.
- **Open**: two pages facing each other at the hinge (`Spread`), each scrolling by itself. A show is on the
  left and its episodes are on the right, opened at the one to go on with; the schedule's week is on the
  left and what airs, day by day, on the right; Browse has every list and genre on the screen at once.
- **Half open**: the same pages, in the same places. Folding the phone moves nothing but the cards of a
  grid, by a few points, to clear the hinge.
- **Open and upright**: one wide column, with the system's bars along the top and bottom.

The player shares each of these screens between the picture, its controls and the episodes:

- **Open on its side**: the picture has all of it, with the controls over it and the episodes beside it
  when you ask for them.
- **Closed, or upright**: the picture is on top with everything else under it, and nothing over it. Touch
  the picture for just the picture.
- **Folded like a book**: the picture and its controls are on one page, the episodes on the other.
- **Folded like a laptop**: the picture is on the half that stands up, the controls and a row of episodes
  on the half that lies flat.

| iPhone Duo guidance | How the app follows it |
|---|---|
| Resize with the scene, use system containers | A `TabView` with a navigation stack in each tab. `ScreenShape` is measured from the scene and its safe areas and passed down in the environment. |
| Vertical bars | Every toolbar item has an icon and a title, and Play on a show's page uses `.topBarPinnedTrailing` with `.visibilityPriority(.high)`. Where the bars are at the side the title is taken out of the top one (`toolbar(removing: .title)`), which gives the page 58 points more. |
| Arrangement views | The player is an **overlay `ArrangementView`**, and its controls read `overlayArrangementZIndex` to tell a flat screen from a folded one. |
| Full-screen video | The player sets `.toolbarVerticalBehavior(.disabled)`, as Apple suggests for video players. |
| Reserved regions: the fold | `Spread` and the grids read `GeometryProxy.reservedRegions(kind: .division)`. Half open, a grid's cells are all one size, fill both sides, and none lies over the hinge. |
| Reserved regions: cameras | The player's top buttons go where iOS would put a bar: sideways for a corner camera, down for a centered one. |
| Multiple windows | Multiple scenes are on, so the inner display can show two windows. "Open in New Window" appears only when `supportsMultipleWindows` is true, which isn't the case on the outer display. |
| No device or screen checks | Layout uses only container geometry, size classes and reserved regions. The app never checks `userInterfaceIdiom` or the screen size. |

The deployment target is **iOS 27.1**, the first release with `ArrangementView`, `ReservedRegion`,
`toolbarVerticalBehavior` and `overlayArrangementZIndex`. The app is
for iPhone, and the Mac (see below).

## On a Mac

Built for macOS from the same target and the same core, with an interface of its own: the Mac's pages
and player are in `SciRoo/Mac`, and share the iPhone's stores, sources, player model and subtitles.
What the two systems only name differently is named once in `Views/Shared/Platform.swift`.

- **The window** has a sidebar with everywhere there is to go: Home, the Schedule, AniList's lists, the
  Library and every genre. The search field is in the window's bar on all of them (⌘F).
- **Home** opens on what's trending, its art across the whole window with the show's own logo on it
  (TheTVDB's, through ani.zip), Play, and the others to pick from. Under the pointer a card comes
  forward with Play on it: it's found on the sources and plays from there (`QuickPlay`).
- **A show's page** has its art, logo, facts and Play at the top, its episodes as cards (a long show's in
  hundreds), then its seasons, movies and specials, and what's known about it.
- **The Schedule** is a board, a column a day, or any season's shows. **Downloads** are a table.
- **The player** has all of the window, or the screen. Everything that plays it is in one bar that floats
  at the foot: volume, playing, the rest, and the time line under them. It comes with the pointer and
  goes when it rests, and the pointer and the window's three buttons go with it. Click the picture to
  pause, double-click it for full screen; point at the time line to see what's there. The episodes open
  down the side.
- **Keys**, all of them in the Playback menu too: Space plays and pauses, ← → skip ten seconds, ↑ ↓
  are the volume and M silences it, ⌘← ⌘→ change episode, E shows the episodes, S skips the opening,
  C turns subtitles on and off, Z and X show them earlier and later, F is full screen, A fills the
  window, P is picture in picture, and Esc goes back a step at a time.
- **Downloads** go on with the window closed; the Mac stays awake for them. Everything SciRoo keeps
  is in folders of its own in `~/Library/Application Support` and `~/Library/Caches`.

It needs macOS 27.1. It's signed only for running, not by a developer Apple knows, so the first time
a downloaded copy is opened macOS refuses: allow it in System Settings → Privacy & Security.

## Project layout

```
SciRoo/
  App/          SciRooApp (scenes, audio session), RootView (tabs)
  Provider/     HiAnime, Miruro, AnimeHeaven, AnimeGG, Catalog; Discover (AniList's lists)
                (combining, caching, fallback), JS literal / HLS / WebVTT parsers, AniSkip
  Networking/   SafariHTTPClient (URLSession), site addresses, Cloudflare challenge sheet
  Stores/       HistoryStore (history + resume positions), DownloadStore, BrowseStore, preferences
  Mac/          what only the Mac app has: its menus, its player's window and pointer, downloads
  Views/        Home, Browse, Search, History, Detail (fold-aware grid), Player
                (ArrangementView), Schedule, Library, Settings
SciRooTests/    Swift Testing suites for the scrapers, listings, combining sources, HLS, WebVTT,
                AniSkip and history; Live/ holds the end-to-end suites (see Testing)
SciRooUITests/  the UI tour, launch and scroll performance
scripts/        altsource.py (writes the AltStore source for a release),
                gen_xcodeproj.py (writes SciRoo.xcodeproj: targets, settings, schemes),
                ship.sh (tests, builds and publishes from a Mac), e2e_report.py (its end-to-end report)
```

The Xcode project uses folder-synchronized groups, so new files dropped into `SciRoo/` are
picked up automatically. Targets, build settings and schemes come from
`scripts/gen_xcodeproj.py`.

## Building

Everything is built, tested and published on a Mac, by one script. GitHub only hosts the code and
the finished builds; it runs nothing.

```
scripts/ship.sh                      # test and build what's committed, push it, publish it as SciRoo (Testing)
scripts/ship.sh check                # the same tests and build, nothing pushed or published
scripts/ship.sh release 1.0.1 "What's new"   # a full release (--screenshots for fresh ones)
scripts/ship.sh mac                  # only the Mac app, into build/mac
scripts/ship.sh screenshots          # the app folded, light and dark
scripts/ship.sh e2e                  # end to end against the live sites (about 35 minutes)
```

It takes about two and a half minutes: the core tests, the tests on an iPhone Duo simulator (one of
its own, "SciRoo Tests", shut down afterwards), the Release archive and the Mac app. If any of
them fails, nothing is pushed or published. Logs are in `build/logs`. It needs Xcode 27.1 or later
with its iOS simulator, and [`gh`](https://cli.github.com) signed in.

**To run it from Xcode:** open `SciRoo.xcodeproj`, choose the iPhone Duo simulator, and press
Run. To run on a device, choose your team under Signing & Capabilities.

### Testing

**In seconds, without Xcode.** The core (models, the scrapers, combining
sources, caches, parsers) is also a Swift package (`Package.swift`), so it builds and tests
anywhere Swift runs, Linux included:

```
scripts/test-local.sh                 # unit tests, offline (about a second)
scripts/test-local.sh --live          # plus the live suites against the real sites (~30 s)
scripts/test-local.sh --equivalence   # fast parsers vs. the regex versions they replaced
scripts/test-local.sh --bench         # parser timings on full-size pages (optimized build)
```

The live suites count requests per flow too (a show's first play takes 3, later plays 2, a
kept stream none), and the last two modes save real pages from each site to `.build/pages`.

**On the iPhone Duo simulator**, two layers:

- **Unit tests** (`SciRooTests`, scheme `SciRoo`): parsers against saved pages, combining and
  caching, the hedged fallback's timing, history, downloads planning. Offline;
  `scripts/ship.sh` runs them every time.
- **Every playback situation** (`PlayerScenarioTests`, run with them): the real player on a stream
  served by the test itself (`TestStreams`), which refuses, hangs, dies partway or trickles when
  told to. Skipping, resuming, leaving and coming back, expired links, calls, lost networks,
  switching server, audio and source, speed, the sleep timer and the rest.
- **End to end** (scheme `SciRooE2E`), against the live sites, when asked for with
  `scripts/ship.sh e2e` (about 35 minutes):
  - every source on its own: search, episode list, sub and dub streams, subtitles, and proof
    the stream downloads (playlist, a variant, the first segment's bytes, with the player's
    headers);
  - the app's own `PlayerModel` on a real stream: time to resolve, to ready and to the first
    second played; a subtitle line on screen; the AniSkip button and skipping; a resume-style
    seek; the next episode cold and prefetched; switching source from the player; the history
    it writes;
  - real episodes' subtitles at every moment of the episode (`LiveSubtitleTests`): nothing left
    over from a conversion, never more lines than fit (`SCIROO_SUBTITLE_SHOWS` picks the shows,
    `SCIROO_SUBTITLE_SOURCE` the source);
  - AVPlayer start-up compared a few ways, real downloads starting, the MAL-keyed player,
    AniSkip and AniList, hianime's home and listings, the image pipeline, parser speed on
    full-size pages;
  - layout snapshots of every main screen folded, unfolded and unfolded in landscape (plus
    dark mode and large text), since the simulator can't unfold;
  - every state of the player on a real episode, a picture of each (`test8PlayerGallery`), and its
    menus open for a while as it plays (`test7MenusStayOpenWhileItPlays`), and its episode list on a
    season and on a thousand episodes (`test9EpisodesInThePlayer`), and the phone turned at any moment
    (`test10TurningThePhone`: on a regular iPhone too, whose sides measure differently), and everything
    on both halves of a half-open iPhone Duo pressed (`test12FoldedPlayer`: fold the simulator first, a
    test can't)
  - every transition in the app one after another, to be filmed (`test11Motion`)
  - a UI tour (Home → a show from Home → Browse → a listing → Schedule → Search → a show → playback → Library → Settings)
    with a screenshot per step, launch-to-feed time measured by the app, and flinging Home and a
    1,100-episode grid.

  Everything lands in `build/report`: `summary.md` (all of it on one page), `report.md` (every step,
  pass or fail, with timings), `snapshots/`, `ui/` (tour screenshots), `metrics.txt` and the
  logs. The live suites only run when `SCIROO_LIVE=1` (`TEST_RUNNER_SCIROO_LIVE=1` for
  xcodebuild); snapshots need `SCIROO_SNAPSHOT_DIR`.

  A network's own filter can stand in the way: a router that blocks a source answers with a page
  and a certificate of its own, which the app refuses and says so. Downloads
  are checked for real: an MP4 until it's moving, and an HLS episode's first segments
  downloaded, served on the loopback and played offline.

### Testing builds

`scripts/ship.sh` publishes `SciRoo-Testing.ipa` (version `1.0.<build>`, bundle id
`dev.sciroo.SciRoo.testing`) on a prerelease of its own (`testing-<build>`; the last three are
kept) and refreshes the source, so AltStore offers the update at once. The build number is one more
than any published before.

### Releasing

`scripts/ship.sh release 1.0.1 "What's new"` tests and builds that version, pushes, and publishes a
GitHub release with:

- `SciRoo.ipa` (unsigned; AltStore and SideStore sign it with your Apple ID),
- `altsource.json`, the AltStore source: the release's version history plus the testing entry,
- the icon (and fresh screenshots, with `--screenshots`).

`releases/latest/download/altsource.json` always points at the newest release, so the source
URL above never changes. The IPA can also be sideloaded directly (Sideloadly, or re-signed with
your own certificate).

### Icon

A heavy katakana **ア** (the first letter of アニメ, "anime") with anime sparkles, on an
indigo-to-magenta gradient, with dark and tinted variants for the iOS home screen styles.

## Sources

ani-cli has scraped four sites. All four were checked on 2026-12-06:

| ani-cli | Site | Status | In the app |
|---|---|---|---|
| v4.x (until July 2026) | allanime (`allmanga.to`, later `mkissa.to`) | the API keys v4.15 decrypted with are gone from the site | no |
| v5.0 (August 2026) | `anidb.app` | every page redirects to an unrelated site | no |
| v5.1 (September 2026) | hianime (`hianime.at` → `hianime.fm`) | works end to end | yes |
| v5.2+ (25 November 2026) | Miruro (`miruro.cx`) | up; Cloudflare-checks datacenter IPs, so it couldn't be tested from CI | yes |

Beyond ani-cli, the sites other maintained scrapers use (Aniyomi's extensions) were checked on
2026-12-07, end to end where possible:

| Site | Status | In the app |
|---|---|---|
| AnimeHeaven (`animeheaven.me`) | works: plain HTML, direct MP4 with burned-in English subtitles (no dub) | yes |
| AnimeGG (`animegg.org`) | works: sub and dub, MP4 in 360p–1080p (files are served from port 8161, which CI's proxy can't reach) | yes |
| AnimePahe (`animepahe.pw`) | Cloudflare-checks every domain from CI | not yet |
| AnimeParadise | search and episodes work; the stream link is now behind an encrypted call | no |
| AniZone | search runs through Livewire (session-token requests) | not yet |
| Anitaku (Gogoanime clone) | search redirects to a browse page | no |
| AnimeKai, Kaido, 9animetv | unreachable from CI | no |
| KickAssAnime | encrypted player | no |
| YugenAnime | shut down | no |

Miruro's page data is a JavaScript object literal; `Provider/JSLiteral.swift` parses it rather
than copying ani-cli's sed expressions, and `AniCLITests/MiruroTests.swift` checks the shapes
those expressions read.

## Notes

- The hianime scraper follows the ani-cli 5.1.x provider (search → episode list → ZokoAnime embed →
  `window.__P` blob, base64 + XOR `otaku-embed-v1` → HLS master + VTT subtitles). If hianime
  changes its markup, compare `Provider/HiAnime.swift` with the matching ani-cli release.
- `SciRooTests/LiveShapeTests.swift` holds trimmed responses captured from the live site on
  2026-12-06, so a failing test points at the step that changed.
- Upstream ani-cli moved from hianime to Miruro on 2026-11-25. hianime still worked end to end
  when this was written (search → episodes → servers → embed → 360/720/1080 playlist and English
  subtitles), but it may not stay up forever, which is why both are searched.
- This app hosts no content. It plays what the provider site serves. Respect the laws where you live.
