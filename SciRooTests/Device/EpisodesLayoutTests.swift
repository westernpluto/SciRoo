import SwiftUI
import Testing
@testable import SciRoo

/// Where the picture and the episodes go when the list is up, on every screen it opens on.
@Suite("Episodes in the player")
struct EpisodesLayoutTests {
    nonisolated struct Screen: Sendable, CustomTestStringConvertible {
        let name: String
        let size: CGSize
        var safe = EdgeInsets()
        var bar = EdgeInsets(top: 24, leading: 24, bottom: 0, trailing: 24)
        var testDescription: String { name }
    }

    nonisolated static let screens = [
        Screen(name: "Duo, folded", size: CGSize(width: 466, height: 678), safe: EdgeInsets(top: 82, leading: 0, bottom: 34, trailing: 0),
               bar: EdgeInsets(top: 24, leading: 24, bottom: 0, trailing: 84)),
        Screen(name: "Duo, open", size: CGSize(width: 951, height: 669), safe: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 0)),
        Screen(name: "Duo, open and turned", size: CGSize(width: 669, height: 951), safe: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)),
        Screen(name: "iPhone", size: CGSize(width: 402, height: 874), safe: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0),
               bar: EdgeInsets(top: 62, leading: 24, bottom: 0, trailing: 24)),
        Screen(name: "iPhone, turned", size: CGSize(width: 874, height: 402), safe: EdgeInsets(top: 0, leading: 62, bottom: 20, trailing: 62)),
    ]

    @Test(arguments: screens, [CGSize(width: 1920, height: 1080), CGSize(width: 640, height: 480), .zero])
    func nothingIsOverAnything(_ screen: Screen, video: CGSize) {
        let layout = EpisodesLayout.make(screen: screen.size, safe: screen.safe, bar: screen.bar, video: video)
        let whole = CGRect(origin: .zero, size: screen.size).insetBy(dx: -0.5, dy: -0.5)
        #expect(whole.contains(layout.picture) && whole.contains(layout.header) && whole.contains(layout.list))
        #expect(!layout.picture.insetBy(dx: 0.5, dy: 0.5).intersects(layout.list))
        #expect(!layout.picture.insetBy(dx: 0.5, dy: 0.5).intersects(layout.header))
        #expect(!layout.list.insetBy(dx: 0.5, dy: 0.5).intersects(layout.header))
        #expect(layout.isBeside == (screen.size.width > screen.size.height))
        // clear of the camera, wherever it is
        #expect(layout.header.minY >= screen.bar.top && layout.list.maxX <= screen.size.width - (layout.isBeside ? screen.safe.trailing : 0))
        // room for the picture's shape, for a title, and for three episodes at the least
        let shape = video == .zero ? 16.0 / 9 : video.width / video.height
        #expect(abs(layout.picture.width / layout.picture.height - shape) < 0.01)
        #expect(layout.header.width >= 230)
        #expect(layout.list.height >= 270)
    }

    /// A turned iPhone's sides measure 62 one time and a hair less the next: the same, once kept
    /// (the player laid itself out for ever over the difference).
    @Test func measurementsSettle() {
        #expect(CGFloat(61.999999999999886).settled == 62)
        #expect(CGFloat(233.3333333).settled == CGFloat(700.0 / 3).settled)
        let turned = EdgeInsets(top: 0, leading: 62, bottom: 20, trailing: 61.999999999999886)
        #expect(turned.settled == EdgeInsets(top: 0, leading: 62, bottom: 20, trailing: 62))
    }

    /// Long shows get stops to go to; a season doesn't.
    @Test func stops() {
        func episodes(_ count: Int) -> [Episode] { (1...count).map { Episode(id: "\($0)", number: "\($0)") } }
        #expect(EpisodeJump.stops(episodes(28)).isEmpty)
        #expect(EpisodeJump.stops(episodes(64)).map(\.title) == ["1–25", "26–50", "51–64"])
        let long = EpisodeJump.stops(episodes(1180))
        #expect(long.count == 12 && long.last?.title == "1101–1180" && long.last?.id == 1100)
        #expect(EpisodeJump.stops(episodes(101)).last?.title == "101")
    }

    /// What a row says: how long, how much is left, that it's been seen, that it's playing.
    @Test func lines() {
        let episode = Episode(id: "7", number: "7", title: "Like a Fairy Tale", runtime: 24)
        #expect(EpisodeLines(episode, progress: nil, isCurrent: false).title == "7. Like a Fairy Tale")
        #expect(EpisodeLines(episode, progress: nil, isCurrent: false).meta == "24 min")
        #expect(EpisodeLines(episode, progress: EpisodeProgress(position: 600, duration: 1440), isCurrent: false).meta == "14 min left")
        #expect(EpisodeLines(episode, progress: EpisodeProgress(position: 1430, duration: 1440), isCurrent: false).meta == "Watched")
        #expect(EpisodeLines(episode, progress: EpisodeProgress(position: 600, duration: 1440), isCurrent: true).meta == "Now Playing · 14 min left")
        #expect(EpisodeLines(Episode(id: "8", number: "8"), progress: nil, isCurrent: false).title == "Episode 8")
        #expect(EpisodeLines(Episode(id: "8", number: "8"), progress: nil, isCurrent: false).meta == nil)
    }

    /// The time line's parts, named where there's room: every opening and ending has its colour, no
    /// two names touch, and none leaves the line.
    @Test(arguments: [CGFloat(214), 300, 760]) func chapters(width: CGFloat) {
        func part(_ kind: AniSkip.Interval.Kind, _ start: Double, _ end: Double) -> AniSkip.Interval { AniSkip.Interval(kind: kind, start: start, end: end) }
        let total = 1440.0
        for parts in [[part(.opening, 0, 90), part(.ending, 1340, 1430)],
                      [part(.recap, 0, 45), part(.opening, 60, 150), part(.ending, 1290, 1380)],
                      [part(.opening, 700, 790)], [part(.mixedEnding, 1400, 1440)], []] {
            let chapters = Chapter.all(parts, total: total, width: width)
            #expect(chapters.count == parts.count)
            #expect(chapters.contains { !$0.name.isEmpty } == !parts.isEmpty)
            for (chapter, given) in zip(chapters, parts) {
                #expect(abs(chapter.start - width * given.start / total) < 0.01 && abs(chapter.end - width * given.end / total) < 0.01)
            }
            let names = chapters.filter { !$0.name.isEmpty }.map { ($0.label - Chapter.width(of: $0.name) / 2)...($0.label + Chapter.width(of: $0.name) / 2) }
            for name in names { #expect(name.lowerBound >= -0.01 && name.upperBound <= width + 0.01) }
            for (a, b) in zip(names, names.dropFirst()) { #expect(b.lowerBound - a.upperBound >= 5.9) }
        }
        #expect(Chapter.all([part(.opening, 0, 90)], total: 0, width: 300).isEmpty)
        #expect(Chapter.all([part(.ending, 1340, 1430)], total: total, width: 760).first?.name == "Ending")
    }

    /// The carousel's place, from how far it's been scrolled: whole at every show, not a little less
    /// at each.
    @Test func carouselPlace() {
        let travel = HeroTravel()
        #expect(travel.place == 0)
        travel.page = 861.33
        for show in 0..<6 {
            travel.offset = (861.33 * CGFloat(show)).settled
            #expect(travel.place == CGFloat(show))
        }
        travel.offset = 861.33 * 2.5
        #expect(abs(travel.place - 2.5) < 0.001)
    }
}
