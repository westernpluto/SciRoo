import Foundation
import Testing
@testable import SciRoo

/// Parsers against full-size pages fetched now (the unit-test fixtures are trimmed): how long
/// each takes, averaged over a few runs. A slow parser shows up here before it shows up as a
/// stutter on the phone.
@Suite("Live: parser speed", .serialized, .enabled(if: Live.isEnabled), .timeLimit(.minutes(5)))
struct LiveParserSpeedTests {
    @Test func fullPages() async throws {
        let area = "Parsing"
        let base = HiAnime.base

        let home = try await HiAnime.shared.get(base.appending(path: "home"))
        await time(area, "home page", bytes: home.utf8.count) { HiAnime.parseHome(home).sections.count }

        let popular = try await HiAnime.shared.get(base.appending(path: "most-popular"))
        await time(area, "listing page", bytes: popular.utf8.count) { HiAnime.parseCategoryPage(popular, page: 1).items.count }

        let search = try await HiAnime.shared.get(base.appending(path: "search").appending(queryItems: [URLQueryItem(name: "keyword", value: "one piece")]))
        await time(area, "search page", bytes: search.utf8.count) { HiAnime.parseSearchResults(search).count }

        // the longest episode list there is
        if let onePiece = HiAnime.parseSearchResults(search).first(where: { Anime.matchKey($0.title) == "one piece" }) {
            let numericID = onePiece.id.components(separatedBy: "-").last ?? onePiece.id
            let list = try await HiAnime.shared.get(base.appending(path: "api/theme/episode/list/\(numericID)"))
            await time(area, "One Piece episode list", bytes: list.utf8.count) {
                HiAnime.parseEpisodes(list, slug: onePiece.id).count
            }
        }

        let heaven = try await ProviderHTTP.fetch(AnimeHeaven.base.appending(path: "search.php").appending(queryItems: [URLQueryItem(name: "s", value: "one piece")])).body
        await time(area, "AnimeHeaven search", bytes: heaven.utf8.count) { AnimeHeaven.parseSearchResults(heaven).count }

        // merging four sources' worth of results
        let lists = await withTaskGroup(of: [Anime].self, returning: [[Anime]].self) { group in
            for source in Source.allCases { group.addTask { (try? await Catalog.search("one piece", in: source)) ?? [] } }
            var lists: [[Anime]] = []
            for await list in group { lists.append(list) }
            return lists
        }
        await time(area, "merge \(lists.map(\.count).reduce(0, +)) results", bytes: 0) { Catalog.merge(lists).count }
    }

    /// Runs `body` five times off the main actor and records the average.
    private func time(_ area: String, _ name: String, bytes: Int, _ body: @escaping @Sendable () -> Int) async {
        let (average, count) = await Task.detached(priority: .userInitiated) { () -> (Double, Int) in
            let clock = ContinuousClock()
            var count = 0
            let start = clock.now
            for _ in 0..<5 { count = body() }
            return ((clock.now - start).inSeconds / 5, count)
        }.value
        let size = bytes > 0 ? " of \(bytes / 1024) KB" : ""
        LiveReport.shared.record(.init(area: area, step: name, ok: count > 0, seconds: average,
                                       detail: "\(count) items\(size), \(String(format: "%.1f", average * 1000)) ms each"))
    }
}
