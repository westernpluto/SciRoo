import SwiftUI
import Testing
import UIKit
@testable import SciRoo

/// Renders the main screens, filled with live data, at the iPhone Duo's sizes: folded (the
/// outer display, as the simulator runs), and unfolded in portrait and landscape (the inner
/// display, which the simulator can't switch to). The PNGs go to `SCIROO_SNAPSHOT_DIR` for
/// review; nothing is compared, so a layout change never fails the build.
@Suite("Layout snapshots", .serialized, .enabled(if: Snapshots.directory != nil), .timeLimit(.minutes(15)))
struct LayoutSnapshotTests {
    static let styledASS = #"""
    [Script Info]
    PlayResX: 640
    PlayResY: 360

    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Default,Trebuchet MS,24,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,-1,0,0,0,100,100,0,0,1,2,1,2,40,40,18,1
    Style: Box,Arial,18,&H00FFFFFF,&H000000FF,&H99000000,&H00000000,0,0,0,0,100,100,0,0,3,3,0,1,30,30,20,1

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 1,0:00:04.00,0:00:08.00,Default,,0,0,0,,{\pos(470,120)\frz12\c&H3CC8FF&\fs28\fscx120}Hidden Cafe
    Dialogue: 0,0:00:04.00,0:00:08.00,Box,,0,0,0,,Previously…
    Dialogue: 0,0:00:05.00,0:00:08.00,Default,,0,0,0,,{\fad(200,200)}I {\u1}never{\u0} said {\s1}that{\s0} this.
    """#

    /// The harder parts: a karaoke sweep halfway through a syllable, a line turned in 3D, a soft
    /// glow, a vector drawing, a clipped and slanted line, underline and strikeout.
    static let effectsASS = #"""
    [Script Info]
    PlayResX: 640
    PlayResY: 360
    ScaledBorderAndShadow: yes

    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Default,Arial,26,&H00FFFFFF,&H00B0B0B0,&H00202020,&H80000000,-1,0,0,0,100,100,0,0,1,2,2,2,30,30,20,1
    Style: Kara,Trebuchet MS,28,&H0040C0FF,&H00FFFFFF,&H00602000,&H00000000,-1,0,0,0,100,100,0,0,1,2,0,8,30,30,16,1

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:00.00,0:00:05.00,Kara,,0,0,0,,{\kf100}Ka{\kf100}ra{\kf100}o{\kf100}ke
    Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,{\pos(150,150)\frx30\fry-25\fs36\c&H66CCFF&}Turned
    Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,{\pos(480,150)\blur3\bord4\3c&H0000FF&}Soft glow
    Dialogue: 1,0:00:00.00,0:00:05.00,Default,,0,0,0,,{\an7\pos(40,40)\p1\c&H3399FF&\bord1}m 0 0 l 60 0 60 30 0 30{\p0}
    Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,{\pos(320,230)\clip(240,200,400,260)\fs40\fax-0.3}Clipped slant
    Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,I {\u1}underline{\u0} and {\s1}strike{\s0} this
    """#

    /// The rest of the format: a banner, text scrolling up through a band (fading at its
    /// edges), vertical text, colour emoji, and one box behind a whole line (BorderStyle 4).
    static let moreASS = #"""
    [Script Info]
    PlayResX: 640
    PlayResY: 360
    ScaledBorderAndShadow: yes
    YCbCr Matrix: TV.709

    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Default,Arial,26,&H00FFFFFF,&H00B0B0B0,&H00202020,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,30,30,20,1
    Style: Boxed,Arial,22,&H00FFFFFF,&H000000FF,&H00000000,&H60301010,0,0,0,0,100,100,0,0,4,6,0,2,30,30,20,1

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:00.00,0:00:30.00,Default,,0,0,0,Banner;8,A banner crosses the screen ★ and goes on
    Dialogue: 0,0:00:00.00,0:00:30.00,Default,,0,0,0,Scroll up;60;250;12;30,Rolling up\NAnother line\NAnd a third
    Dialogue: 0,0:00:00.00,0:00:30.00,Default,,0,0,0,,{\an5\pos(560,170)\fn@Hiragino Sans\frz270\fs30}縦書きのテキスト
    Dialogue: 0,0:00:00.00,0:00:30.00,Default,,0,0,0,,{\an5\pos(120,170)\fs48}😀🎉
    Dialogue: 0,0:00:00.00,0:00:30.00,Boxed,,0,0,0,,One box behind\Nthe whole line
    """#

    static let styledVTT = """
    WEBVTT

    00:00:04.000 --> 00:00:08.000 line:0
    [The Kingdom of Ruin]

    00:00:04.500 --> 00:00:08.000
    <i>(He's not listening…)</i>
    """

    @Test func everyScreenAtEverySize() async throws {
        let history = HistoryStore(fileURL: URL.temporaryDirectory.appending(path: "snapshot-history-\(UUID().uuidString).json"))
        let browse = BrowseStore()
        let downloads = DownloadStore.shared
        await browse.loadHome(force: true)

        // a few shows "in progress" (as found on a source), so Continue Watching and the Library
        // have something to show
        for (index, query) in ["One Piece", "Solo Leveling", "Dandadan", "Kaiju No. 8", "Blue Lock"].enumerated() {
            guard let found = (try? await Catalog.search(query, in: .hianime))?.first else { continue }
            let episode = Episode(id: "snapshot-\(index)", number: String(index + 2), source: found.source)
            history.record(found, episode: episode, mode: .sub)
            history.updateProgress(for: found, episode: episode, position: Double(300 + index * 200), duration: 1420)
        }
        let show = (try? await Catalog.search(Live.query, in: .hianime)).flatMap { Live.pick(from: $0) }
        if let show { history.record(show, episode: Episode(id: "snapshot-show", number: "4", source: show.source), mode: .sub) }
        // an episode as the guide describes it, for its long-press preview
        var sheetEpisode: Episode?
        if let show, let list = try? await Catalog.episodes(for: show) {
            sheetEpisode = list.episodes.first(where: { $0.overview != nil }) ?? list.episodes.first
        }
        let titan = (try? await Catalog.search("Attack on Titan", in: .hianime))?.first { Anime.matchKey($0.title) == "attack on titan" }
        // a movie, part watched (Play is Resume, with the time left), and one not out yet
        let movie = (try? await Catalog.search("Suzume", in: .hianime))?.first
        if let movie, let film = try? await Catalog.episodes(for: movie).episodes.first {
            history.record(movie, episode: film, mode: .sub)
            history.updateProgress(for: movie, episode: film, position: 2900, duration: 7260)
        }
        let upcoming = (try? await Catalog.search("Eminence in Shadow Lost Echoes", in: .hianime))?
            .first { $0.title.localizedCaseInsensitiveContains("lost echoes") }

        func screen<Content: View>(_ content: Content) -> AnyView {
            AnyView(NavigationStack { content.browseDestinations() }
                .measuresWideLayout()
                .environment(history)
                .environment(browse)
                .environment(downloads))
        }

        let sizes = Snapshots.sizes()
        LiveReport.shared.note("Snapshot sizes: " + sizes.map { "\($0.name) \(Int($0.size.width))×\(Int($0.size.height)) pt" }.joined(separator: ", ")
            + " (screen scale \(Snapshots.scale))")
        for (index, size) in sizes.enumerated() {
            // the first size waits for the network; later ones mostly hit caches
            let settle: Duration = index == 0 ? .seconds(6) : .seconds(3)
            await Snapshots.render(RootView().environment(history).environment(browse).environment(downloads),
                                   size: size, name: "root", settle: settle)
            await Snapshots.render(screen(HomeView()), size: size, name: "home", settle: settle)
            await Snapshots.render(screen(BrowseView()), size: size, name: "browse", settle: settle)
            // subtitles as the player draws them, over a 16:9 picture: ASS dialogue, a sign
            // along the top and one placed over the picture, italics; and WebVTT's standard look
            let ass = Subtitles.parse(SubtitlesTests.crunchyroll)
            for (name, time) in [("subtitles-dialogue", 13.0), ("subtitles-sign", 16.0), ("subtitles-italics", 20.0)] {
                await Snapshots.render(SubtitleSample(cues: WebVTT.active(at: time, in: ass)), size: size, name: name, settle: .milliseconds(300))
            }
            let vtt = [WebVTT.Cue(start: 0, end: 1, text: "When I entered elementary school,\nmy dad left home.")]
            await Snapshots.render(SubtitleSample(cues: vtt), size: size, name: "subtitles-webvtt", settle: .milliseconds(300))
            // what files say beyond words, all at once: a turned sign, a boxed line, one halfway
            // through fading in, underline and strikeout; WebVTT italics and a sign up top
            let styled = Subtitles.parse(Self.styledASS) + WebVTT.parse(Self.styledVTT)
            await Snapshots.render(SubtitleSample(cues: WebVTT.active(at: 5.1, in: styled.sorted { $0.start < $1.start }), clock: 5.1),
                                   size: size, name: "subtitles-styles", settle: .milliseconds(300))
            // the same ASS as SciRoo's renderer draws it, as the player shows it
            for (name, file, time) in [("ass-dialogue", SubtitlesTests.crunchyroll, 13.0), ("ass-sign", SubtitlesTests.crunchyroll, 16.0),
                                       ("ass-styles", Self.styledASS, 5.1), ("ass-effects", Self.effectsASS, 2.5),
                                       ("ass-more", Self.moreASS, 1.0)] {
                await Snapshots.render(ASSSample(file: file, time: time), size: size, name: "subtitles-\(name)", settle: .milliseconds(300))
            }
            await Snapshots.render(screen(CategoryGridView(category: .popular)), size: size, name: "category", settle: settle)
            if let show {
                await Snapshots.render(screen(AnimeDetailView(anime: show)), size: size, name: "detail", settle: settle + .seconds(2))
                // a show with many seasons, movies and specials
                if let titan = titan {
                    await Snapshots.render(screen(AnimeDetailView(anime: titan)), size: size, name: "detail-seasons", settle: .seconds(4))
                }
                if let movie {
                    await Snapshots.render(screen(AnimeDetailView(anime: movie)), size: size, name: "detail-movie", settle: .seconds(4))
                }
                if let upcoming {
                    await Snapshots.render(screen(AnimeDetailView(anime: upcoming)), size: size, name: "detail-upcoming", settle: .seconds(4))
                }
                // an episode's long-press preview
                if let episode = sheetEpisode {
                    await Snapshots.render(EpisodePreview(episode: episode, progress: EpisodeProgress(position: 600, duration: 1420))
                                               .frame(maxWidth: .infinity, maxHeight: .infinity)
                                               .background(.background)
                                               .environment(history).environment(browse).environment(downloads),
                                           size: size, name: "episode-preview", settle: .seconds(3))
                }
            }
            await Snapshots.render(screen(ScheduleView()), size: size, name: "schedule", settle: .seconds(5))
            await Snapshots.render(screen(ScheduleView(mode: .seasons)), size: size, name: "schedule-seasons", settle: .seconds(5))
            await Snapshots.render(screen(LibraryView()), size: size, name: "library", settle: .seconds(5))
            await Snapshots.render(screen(SearchView()), size: size, name: "search", settle: .seconds(1))
            await Snapshots.render(SettingsView().environment(history).environment(browse).environment(downloads),
                                   size: size, name: "settings", settle: .seconds(1))
        }

        // dark mode and large text, folded and unfolded
        for size in sizes.prefix(2) {
            await Snapshots.render(screen(HomeView()), size: size, name: "home-dark", style: .dark, settle: .seconds(3))
            if let show {
                await Snapshots.render(screen(AnimeDetailView(anime: show)), size: size, name: "detail-dark", style: .dark, settle: .seconds(3))
                await Snapshots.render(screen(AnimeDetailView(anime: show)).environment(\.dynamicTypeSize, .accessibility2),
                                       size: size, name: "detail-largetext", settle: .seconds(3))
            }
        }
        #expect(Snapshots.written > 0)
    }
}

@MainActor
enum Snapshots {
    nonisolated static var directory: URL? {
        guard let path = ProcessInfo.processInfo.environment["SCIROO_SNAPSHOT_DIR"], !path.isEmpty else { return nil }
        return URL(filePath: path, directoryHint: .isDirectory)
    }

    static var written = 0

    struct Size {
        let name: String
        let size: CGSize
    }

    static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    static var scale: CGFloat { scene?.screen.scale ?? 3 }

    /// Folded: the screen the simulator shows. Unfolded: the inner display (2007 × 2853 pixels).
    static func sizes() -> [Size] {
        let folded = scene?.screen.bounds.size ?? CGSize(width: 466, height: 678)
        let inner = CGSize(width: (2007 / scale).rounded(), height: (2853 / scale).rounded())
        return [
            Size(name: "folded", size: folded),
            Size(name: "unfolded", size: inner),
            Size(name: "unfolded-landscape", size: CGSize(width: inner.height, height: inner.width)),
        ]
    }

    /// Shows `view` in its own window of `size`, lets it load for `settle`, and saves a PNG.
    static func render(_ view: some View, size: Size, name: String, style: UIUserInterfaceStyle = .light,
                       settle: Duration) async {
        guard let directory, let scene else { return }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size.size)
        window.overrideUserInterfaceStyle = style
        // The simulator runs on the outer display, which moves bars to the side; the inner
        // display keeps them where they usually are. Unfolded sizes are drawn that way.
        let unfolded = size.name.hasPrefix("unfolded")
        let host = UIHostingController(rootView: unfolded ? AnyView(view.toolbarVerticalBehavior(.disabled)) : AnyView(view))
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try? await Task.sleep(for: settle)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let data = image.pngData() else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "\(size.name)-\(name).png")
        do {
            try data.write(to: file, options: .atomic)
            written += 1
        } catch {
            LiveReport.shared.note("Couldn't write \(file.lastPathComponent): \(error)")
        }
    }
}

/// A 16:9 picture (a gradient standing in for video) with subtitle lines on it, as the player
/// lays them out.
struct SubtitleSample: View {
    let cues: [WebVTT.Cue]
    var clock: Double = 0
    var scale = 1.0
    var bottomInset: CGFloat = 14

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // placed as the player's video is: centred on the whole screen, safe areas and all
            LinearGradient(colors: [Color(red: 0.55, green: 0.7, blue: 0.85), Color(red: 0.85, green: 0.8, blue: 0.7)],
                           startPoint: .top, endPoint: .bottom)
                .aspectRatio(16 / 9, contentMode: .fit)
                .ignoresSafeArea()
        }
        .overlay {
            SubtitleOverlay(cues: cues, clock: clock, videoSize: CGSize(width: 1920, height: 1080), fill: false, scale: scale, bottomInset: bottomInset)
        }
    }
}

/// A 16:9 picture with ASS drawn on it by SciRoo's renderer, placed as the player places it.
private struct ASSSample: View {
    let file: String
    let time: Double

    var body: some View {
        GeometryReader { proxy in
            let picture = SubtitleOverlay.pictureRect(video: CGSize(width: 1920, height: 1080), in: proxy.size, fill: false)
            ZStack(alignment: .topLeading) {
                Color.black
                LinearGradient(colors: [Color(red: 0.55, green: 0.7, blue: 0.85), Color(red: 0.85, green: 0.8, blue: 0.7)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(width: picture.width, height: picture.height)
                    .offset(x: picture.minX, y: picture.minY)
                if let renderer = ASSRenderer(content: file),
                   let frame = renderer.renderNow(at: time, frame: CGSize(width: picture.width * 2, height: picture.height * 2),
                                                  storage: CGSize(width: 1920, height: 1080)).frame {
                    Image(decorative: frame.image, scale: 2)
                        .offset(x: picture.minX + frame.rect.minX / 2, y: picture.minY + frame.rect.minY / 2)
                }
            }
        }
        .ignoresSafeArea()
    }
}
