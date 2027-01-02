import SwiftUI
import Testing
import UIKit
@testable import SciRoo

/// Things on screen move only when something moves them: what's drawn is followed, a frame at a
/// time, while pictures come in, pages change and lists open.
@Suite("Motion", .serialized, .timeLimit(.minutes(2)))
struct MotionTests {
    /// Shows a view in a window of its own.
    @MainActor final class Stage {
        let window: UIWindow
        init(_ view: some View, size: CGSize = CGSize(width: 951, height: 669)) throws {
            window = UIWindow(windowScene: try #require(Snapshots.scene))
            // (a window's made as large as the screen whatever it's told: the view has its size inside it)
            let root = UIViewController(), host = UIHostingController(rootView: view)
            root.view.backgroundColor = .black
            root.addChild(host)
            host.view.frame = CGRect(origin: .zero, size: size)
            root.view.addSubview(host.view)
            host.didMove(toParent: root)
            window.rootViewController = root
            window.isHidden = false
        }
        func close() {
            window.isHidden = true
            window.rootViewController = nil
        }

        var scroller: UIScrollView? {
            func find(_ view: UIView) -> UIScrollView? {
                if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
                for child in view.subviews { if let found = find(child) { return found } }
                return nil
            }
            return find(window)
        }

        /// Where every picture is on its page now, as it's drawn (scrolling doesn't change it).
        func pictures(on page: UIView, wide: ClosedRange<CGFloat>) -> [ObjectIdentifier: CGRect] {
            var found: [ObjectIdentifier: CGRect] = [:]
            func look(_ layer: CALayer) {
                let shown = layer.presentation() ?? layer
                if layer.contents != nil, wide.contains(shown.bounds.width), !layer.isHidden {
                    found[ObjectIdentifier(layer)] = shown.convert(shown.bounds, to: page.layer.presentation() ?? page.layer)
                }
                layer.sublayers?.forEach(look)
            }
            look(page.layer)
            return found
        }

        /// How far any picture strays from where it ends up on its page, while it's scrolled by
        /// `step` a frame.
        func straying(on page: UIScrollView, wide: ClosedRange<CGFloat>, step: CGFloat, frames: Int) async -> (pictures: Int, by: CGFloat) {
            var seen: [ObjectIdentifier: [CGRect]] = [:]
            for _ in 0..<frames {
                page.contentOffset.y = max(min(page.contentOffset.y + step, page.contentSize.height - page.bounds.height), 0)
                await frame()
                for (id, place) in pictures(on: page, wide: wide) { seen[id, default: []].append(place) }
            }
            let by = seen.values.map { places in
                // (a layer may be used again for another row, far off: followed in runs)
                zip(places, places.dropFirst()).map { a, b in let moved = max(abs(a.minY - b.minY), abs(a.minX - b.minX)); return moved < 400 ? moved : 0 }.max() ?? 0
            }.max() ?? 0
            return (seen.count, by)
        }

        struct Effects: CustomStringConvertible {
            var blurs = 0, filters = 0, masks = 0, shadows = 0
            var description: String { "\(blurs) blurs, \(filters) other filters, \(masks) masks, \(shadows) shadows" }
        }

        /// The things on screen that need drawing more than once a frame (iOS's own glass apart).
        func effects() -> Effects {
            var found = Effects()
            func look(_ layer: CALayer, inGlass: Bool) {
                guard !layer.isHidden, layer.opacity > 0.01 else { return }
                let kind = String(describing: type(of: layer)) + String(describing: layer.delegate.map { type(of: $0) })
                let glass = inGlass || kind.contains("Glass") || kind.contains("Backdrop") || kind.contains("SDF")
                if !glass {
                    for filter in layer.filters ?? [] {
                        if String(describing: filter).lowercased().contains("blur") { found.blurs += 1 } else { found.filters += 1 }
                    }
                    if layer.mask != nil { found.masks += 1 }
                    if layer.shadowOpacity > 0 { found.shadows += 1 }
                }
                layer.sublayers?.forEach { look($0, inGlass: glass) }
            }
            look(window.layer, inGlass: false)
            return found
        }

        /// The main thread's time in each of the frames after something's done, in milliseconds.
        func costs(frames: Int, after change: () -> Void) async -> [Double] {
            await frame()
            var last = MotionTests.mainThreadSeconds(), costs: [Double] = []
            change()
            for _ in 0..<frames {
                await frame()
                let now = MotionTests.mainThreadSeconds()
                costs.append((now - last) * 1000)
                last = now
            }
            return costs
        }

        /// Live glass: each piece blurs what's behind it again for every frame of the video.
        var glass: Int {
            func count(_ layer: CALayer) -> Int {
                (String(describing: type(of: layer)) == "CABackdropLayer" ? 1 : 0) + (layer.sublayers ?? []).reduce(0) { $0 + count($1) }
            }
            return count(window.layer)
        }

        /// One frame drawn.
        func frame() async {
            await withCheckedContinuation { continuation in
                let link = Tick { continuation.resume() }
                link.start()
            }
        }

        private final class Tick: NSObject {
            let done: () -> Void
            init(_ done: @escaping () -> Void) { self.done = done }
            func start() { CADisplayLink(target: self, selector: #selector(tick)).add(to: .main, forMode: .common) }
            @objc private func tick(_ link: CADisplayLink) { link.invalidate(); done() }
        }
    }

    /// A show's episodes, their pictures coming in a little after the rows they're in.
    @Test func thumbnailsArriveInPlace() async throws {
        let server = try await TestStreams.start()
        for (name, delay) in [("a", 0.15), ("b", 0.3), ("c", 0.45)] { server.set(.slow(delay), for: name) }
        let episodes = (1...120).map { number in
            Episode(id: "\(number)", number: "\(number)", source: .miruro, title: number.isMultiple(of: 3) ? "A title that's long enough to take a second line in its card" : "Episode name",
                    thumbnail: server.picture(number, from: ["a", "b", "c"][number % 3]),
                    overview: number.isMultiple(of: 2) ? "One line." : "What it's about, at some length, so that it takes more than the one line its neighbour does, and then a little more than that.", runtime: 24)
        }
        let history = HistoryStore(fileURL: URL.temporaryDirectory.appending(path: "motion-\(UUID().uuidString).json"))
        let stage = try Stage(FoldAwareEpisodeGrid(anime: Anime(id: "motion", title: "Motion"), episodes: episodes, lastWatched: nil, onPlay: { _ in }) {
            Text("Header").frame(height: 200)
        }
        .environment(history).environment(DownloadStore.shared).environment(\.isWideLayout, true))
        defer { stage.close() }
        try await Task.sleep(for: .seconds(0.8))
        let scroller = try #require(stage.scroller)
        var worst: CGFloat = 0, seen = 0
        for step in [CGFloat(6), 18, 45, 90] {
            let (pictures, by) = await stage.straying(on: scroller, wide: 180...460, step: step, frames: 90)
            seen += pictures
            worst = max(worst, by)
            print("MOTION step \(step): \(pictures) pictures, moved by \(by)")
        }
        #expect(seen >= 20, "The pictures weren't found on screen: \(seen)")
        #expect(worst < 1, "A thumbnail moved \(Int(worst)) points on its page")
    }

    /// The same in a page as the app has it: tabs, a bar whose title comes up as the page's own goes,
    /// and wide art across the top that arrives late.
    @Test func thumbnailsArriveInPlaceOnTheirPage() async throws {
        struct Page: View {
            let episodes: [Episode]
            let art: URL
            @State private var hero: URL?
            @State private var passed = false
            var body: some View {
                TabView {
                    Tab("Home", systemImage: "house") {
                        NavigationStack {
                            FoldAwareEpisodeGrid(anime: Anime(id: "motion", title: "Motion"), episodes: episodes, lastWatched: "2", hero: hero,
                                                 onTitlePassed: { passed = $0 }, onPlay: { _ in }) {
                                VStack(alignment: .leading) { Text("Header").font(.largeTitle); Text(String(repeating: "About it. ", count: 60)) }
                            }
                            .navigationTitle("Motion").navigationBarTitleDisplayMode(.inline)
                            .toolbar { ToolbarItem(placement: .principal) { Text("Motion").opacity(passed ? 1 : 0).animation(.easeInOut, value: passed) } }
                            .refreshable {}
                        }
                        .measuresScreen()
                    }
                    Tab("Search", systemImage: "magnifyingglass") { Text("Search") }
                }
                .task { try? await Task.sleep(for: .seconds(0.5)); hero = art }
            }
        }
        let server = try await TestStreams.start()
        for (name, delay) in [("a", 0.1), ("b", 0.25), ("c", 0.4)] { server.set(.slow(delay), for: name) }
        let episodes = (1...120).map { number in
            Episode(id: "\(number)", number: "\(number)", source: .miruro, title: number.isMultiple(of: 3) ? "A title that's long enough to take a second line in its card" : "Episode name",
                    thumbnail: server.picture(number, from: ["a", "b", "c"][number % 3]),
                    overview: number.isMultiple(of: 2) ? "One line." : "What it's about, at some length, so that it takes more than the one line its neighbour does, and then a little more than that.", runtime: 24)
        }
        let history = HistoryStore(fileURL: URL.temporaryDirectory.appending(path: "motion-\(UUID().uuidString).json"))
        for size in [CGSize(width: 951, height: 669), CGSize(width: 466, height: 678)] {
            let stage = try Stage(Page(episodes: episodes, art: server.picture(500, from: "c")).environment(history).environment(DownloadStore.shared), size: size)
            defer { stage.close() }
            try await Task.sleep(for: .seconds(1.6)) // (the art's in)
            let scroller = try #require(stage.scroller)
            for step in [CGFloat(9), 30, 80, -60] {
                let (pictures, by) = await stage.straying(on: scroller, wide: 120...460, step: step, frames: 80)
                print("MOTION page \(Int(size.width)) step \(step): \(pictures) pictures, moved by \(by)")
                #expect(by < 1, "A thumbnail moved \(Int(by)) points on its page (\(Int(size.width)) wide, \(step) a frame)")
            }
        }
    }

    /// The player's list scrolled at a steady pace over a playing episode: what each frame costs.
    @Test func episodeListIsLight() async throws {
        let rig = try await PlayerScenarioTests.Rig()
        let pictures = try await TestStreams.start()
        rig.anime = Anime(id: "light", title: "Light", source: .miruro, malID: 1)
        rig.episodes = (1...300).map {
            Episode(id: "\($0)", number: "\($0)", source: .miruro, title: "An episode's name, number \($0)", thumbnail: pictures.picture($0, from: "a"),
                    overview: "What it's about, at some length, so that it takes two lines of its row in the list.", runtime: 24)
        }
        let model = rig.play()
        defer { model.teardown() }
        try await rig.begun()
        let stage = try Stage(PlayerArrangement(model: model, close: {}).toolbarVerticalBehavior(.disabled).environment(rig.history).preferredColorScheme(.dark))
        defer { stage.close() }
        try await Task.sleep(for: .seconds(0.6))
        model.openEpisodes()
        try await Task.sleep(for: .seconds(1.2))
        let list = try #require(stage.scroller)

        let effects = stage.effects()
        let before = Self.mainThreadSeconds(), start = Date.now
        var last = CACurrentMediaTime(), late = 0, worst = 0.0
        let frames = Int(ProcessInfo.processInfo.environment["SCIROO_FRAMES"] ?? "") ?? 300 // (more, to profile it)
        for index in 0..<frames {
            list.contentOffset.y += 14
            if index % 60 == 30 { rig.history.updateProgress(for: rig.anime, episode: rig.episodes[0], position: Double(index), duration: 150) } // (as it does while it plays)
            await stage.frame()
            let now = CACurrentMediaTime(), took = now - last
            last = now
            if took > 0.025 { late += 1 }
            worst = max(worst, took)
        }
        let cost = (Self.mainThreadSeconds() - before) / Double(frames) * 1000
        print(String(format: "MOTION list: %.2f ms of the main thread a frame, %d late frames of %d, worst %.0f ms, %.1f s; %@", cost, late, frames, worst * 1000, Date.now.timeIntervalSince(start), effects.description))
        #expect(effects.blurs == 0, "Something's blurred live behind a list that scrolls over a playing video")
        #expect(effects.masks == 0, "The list is drawn twice to fade its edges")
        #expect(cost < 8, "Each frame of scrolling takes \(cost) ms of the main thread")
    }

    /// A show's episodes flicked through at a steady pace, down iPhone Duo's page for them and in the grid
    /// every other screen has: what each frame costs.
    @Test(arguments: [true, false])
    func episodesScrollLightly(onAPage: Bool) async throws {
        let server = try await TestStreams.start()
        let history = HistoryStore(fileURL: URL.temporaryDirectory.appending(path: "\(UUID()).json"))
        let show = Anime(id: "scroll", title: "Scroll", source: .miruro, malID: 1)
        let episodes = (1...400).map {
            Episode(id: "\($0)", number: "\($0)", source: .miruro, title: "An episode's name, number \($0)", thumbnail: server.picture($0, from: "s"),
                    overview: "What it's about, at some length, so that it takes up all of the lines that there are for it in the list.", runtime: 24)
        }
        let page = Group {
            if onAPage {
                EpisodeRows(anime: show, episodes: episodes, placeholders: 0, lastWatched: nil, mode: .sub, onPlay: { _ in }) { _ in Text("Season 1").frame(height: 38) }
            } else {
                FoldAwareEpisodeGrid(anime: show, episodes: episodes, lastWatched: nil, onPlay: { _ in }) { Text("Season 1").frame(height: 300) }
                    .environment(\.isWideLayout, true)
            }
        }
        let stage = try Stage(page.environment(history).environment(DownloadStore.shared), size: onAPage ? CGSize(width: 371, height: 669) : CGSize(width: 669, height: 669))
        defer { stage.close() }
        try await Task.sleep(for: .seconds(1))
        let list = try #require(stage.scroller)
        let before = Self.mainThreadSeconds()
        var last = CACurrentMediaTime(), late = 0
        for _ in 0..<300 {
            list.contentOffset.y += 14
            await stage.frame()
            let now = CACurrentMediaTime()
            if now - last > 0.025 { late += 1 }
            last = now
        }
        let cost = (Self.mainThreadSeconds() - before) / 300 * 1000
        print(String(format: "MOTION episodes %@: %.2f ms of the main thread a frame, %d late frames of 300", onAPage ? "down a page" : "in a grid", cost, late))
        #expect(cost < 8, "Each frame of scrolling takes \(cost) ms of the main thread")
    }

    /// The list coming in over a playing episode and going again: what each frame of that costs.
    @Test(arguments: [CGSize(width: 951, height: 669), CGSize(width: 678, height: 466)])
    func episodeListSlidesLightly(size: CGSize) async throws {
        let rig = try await PlayerScenarioTests.Rig()
        let pictures = try await TestStreams.start()
        rig.anime = Anime(id: "slide", title: "Slide", source: .miruro, malID: 1)
        rig.episodes = (1...300).map {
            Episode(id: "\($0)", number: "\($0)", source: .miruro, title: "An episode's name, number \($0)", thumbnail: pictures.picture($0, from: "a"),
                    overview: "What it's about, at some length, so that it takes two lines of its row in the list.", runtime: 24)
        }
        rig.startIndex = 200
        let model = rig.play()
        defer { model.teardown() }
        for _ in 0..<100 where !(model.isPlaying && model.currentTime > 0.5) { try await Task.sleep(for: .seconds(0.1)) }
        try #require(model.isPlaying && model.currentTime > 0.5)
        let stage = try Stage(PlayerArrangement(model: model, close: {}).toolbarVerticalBehavior(.disabled).environment(rig.history).preferredColorScheme(.dark), size: size)
        defer { stage.close() }
        try await Task.sleep(for: .seconds(0.8))
        var worst: [Bool: [Double]] = [:]
        for round in 0..<4 {
            model.showControls(autoHide: false)
            try await Task.sleep(for: .seconds(1.1)) // (as long as it takes to reach for the button)
            model.openEpisodes()
            #expect(model.hasEpisodeList, "The list wasn't made before it was asked for")
            for _ in 0..<60 where !model.episodesAreIn { await stage.frame() }
            for isOpening in [true, false] {
                let costs = await stage.costs(frames: 30) { if !isOpening { model.closeEpisodes(showingControls: false) } }
                worst[isOpening, default: []].append(costs.max() ?? 0)
                print("MOTION slide \(Int(size.width)) \(round) \(isOpening ? "in " : "out"): mean \(String(format: "%.1f", costs.reduce(0, +) / 30)) worst \(String(format: "%.1f", costs.max() ?? 0)) ms |",
                      costs.map { String(format: "%.0f", $0) }.joined(separator: " "))
                try await Task.sleep(for: .seconds(0.6))
                #expect(stage.glass == 0, "The controls are still there, out of sight, \(isOpening ? "under" : "after") the list")
            }
        }
        // (the middle of the four: one that something else on the Mac held up doesn't count)
        for (isOpening, frames) in worst {
            #expect(frames.sorted()[1] < 12, "The list \(isOpening ? "opens" : "closes") with a stop: a frame of it took \(frames) ms")
        }
        #expect(stage.effects().blurs == 0)
    }

    /// A tall screen: everything under the picture put away at a touch, and back; and once it's still, it's
    /// still (laid out from its own size, it went round and round).
    @Test(arguments: [CGSize(width: 466, height: 678), CGSize(width: 669, height: 951)])
    func thePictureMovesLightly(size: CGSize) async throws {
        let rig = try await PlayerScenarioTests.Rig()
        let pictures = try await TestStreams.start()
        rig.anime = Anime(id: "tall", title: "Tall", source: .miruro, malID: 1)
        rig.episodes = (1...300).map {
            Episode(id: "\($0)", number: "\($0)", source: .miruro, title: "An episode's name, number \($0)", thumbnail: pictures.picture($0, from: "a"),
                    overview: "What it's about.", runtime: 24)
        }
        rig.startIndex = 200
        let model = rig.play()
        defer { model.teardown() }
        for _ in 0..<100 where !(model.isPlaying && model.currentTime > 0.5) { try await Task.sleep(for: .seconds(0.1)) }
        try #require(model.isPlaying && model.currentTime > 0.5)
        let stage = try Stage(PlayerArrangement(model: model, close: {}).toolbarVerticalBehavior(.disabled).environment(rig.history).preferredColorScheme(.dark), size: size)
        defer { stage.close() }
        try await Task.sleep(for: .seconds(1))
        print("MOTION tall \(Int(size.width)): \(model.standing.map { "\($0.picture)" } ?? "nil")")
        #expect(model.showsStanding)
        var worst: [Double] = [], first: [Double] = []
        for round in 0..<6 {
            let costs = await stage.costs(frames: 30) { model.toggleControls() }
            first.append(costs.first ?? 0) // (nothing has moved yet)
            worst.append(costs.dropFirst().max() ?? 0)
            print("MOTION tall \(Int(size.width)) \(round): mean \(String(format: "%.1f", costs.reduce(0, +) / 30)) worst \(String(format: "%.1f", costs.max() ?? 0)) ms |",
                  costs.map { String(format: "%.0f", $0) }.joined(separator: " "))
            try await Task.sleep(for: .seconds(0.4))
        }
        #expect(model.showsStanding)
        // (the middle of the six: one that something else on the Mac held up doesn't count)
        #expect(worst.sorted()[2] < 12, "The picture moves with a stop: a frame of it took \(worst) ms")
        #expect(first.sorted()[2] < 33, "It's \(first) ms before the picture starts to move")
        let before = Self.mainThreadSeconds()
        try await Task.sleep(for: .seconds(2))
        let load = (Self.mainThreadSeconds() - before) / 2
        print(String(format: "MOTION tall %d still: %.0f%% of the main thread", Int(size.width), load * 100))
        #expect(load < 0.3, "Left alone, the player takes \(load) of the main thread")
    }

    /// The half with the picture, iPhone Duo folded as a laptop (wide) or a book (tall): laid out, it stays so.
    @Test(arguments: [CGSize(width: 669, height: 455), CGSize(width: 455, height: 669)])
    func theFoldedPictureSettles(size: CGSize) async throws {
        let rig = try await PlayerScenarioTests.Rig()
        let model = rig.play()
        defer { model.teardown() }
        try await rig.begun()
        model.setControlsOverlaid(false)
        let stage = try Stage(VideoStageView(model: model).environment(rig.history).preferredColorScheme(.dark), size: size)
        defer { stage.close() }
        try await Task.sleep(for: .seconds(1))
        #expect((model.standing != nil) == (size.height > size.width))
        let before = Self.mainThreadSeconds()
        try await Task.sleep(for: .seconds(1))
        #expect(Self.mainThreadSeconds() - before < 0.3, "It's laid out again and again")
    }

    /// The main thread's own processor time (these tests run on it).
    static func mainThreadSeconds() -> Double {
        var info = thread_basic_info(), count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let thread = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, thread) }
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds + info.system_time.seconds) + Double(info.user_time.microseconds + info.system_time.microseconds) / 1_000_000
    }
}
