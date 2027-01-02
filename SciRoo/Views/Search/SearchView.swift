import SwiftUI

/// What one source answered for the current search.
nonisolated enum SourceOutcome: Equatable, Sendable {
    case loading
    case loaded([Anime])
    case failed(ProviderError)
}

nonisolated struct SourceFailure: Identifiable, Sendable {
    let source: Source
    let error: ProviderError
    var id: Source { source }
}

/// Searches every source at once and shows one combined grid: a show on several sources is
/// listed once and plays from whichever answers, and a series (its seasons, movies and dub
/// listings) is one result, its other shows in its page's seasons row. A source that's slow or
/// failing says so in a line above the results instead of holding them up.
struct SearchView: View {
    #if os(macOS)
    /// What the window's search field asked for.
    let ask: SearchAsk
    #endif
    @Environment(HistoryStore.self) private var history
    @Environment(BrowseStore.self) private var store
    @Environment(\.screenShape) private var shape
    @State private var query = ""
    @State private var submittedQuery = ""
    @State private var outcomes: [Source: SourceOutcome] = [:]
    /// The combined list, merged once each time a source answers rather than on every redraw,
    /// and in the same update as the answer (see `record`), so it's never a frame behind.
    @State private var results: [Anime] = []
    /// AniList's view of the search (which results are one series), asked alongside the sources.
    @State private var series: SeriesIndex?
    /// `results` folded to one per series: what the grid shows.
    @State private var hits: [SeriesHit] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var seriesTask: Task<Void, Never>?
    @State private var geometry = FoldGeometry()
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage(Prefs.recentSearches) private var recentStorage = ""
    @AppStorage(Prefs.preferredSource) private var preferredSource: Source = .hianime

    private var recents: [String] {
        recentStorage.split(separator: "\n").map(String.init)
    }

    /// The preferred source first, so its order leads the combined list.
    private var sources: [Source] {
        [preferredSource] + Source.allCases.filter { $0 != preferredSource }
    }

    private func merged() -> [Anime] {
        Catalog.merge(sources.map { source -> [Anime] in
            if case .loaded(let list)? = outcomes[source] { return list }
            return []
        })
    }

    private var pending: [Source] { sources.filter { outcomes[$0] == .loading } }

    private var failures: [SourceFailure] {
        sources.compactMap { source -> SourceFailure? in
            if case .failed(let error)? = outcomes[source] { return SourceFailure(source: source, error: error) }
            return nil
        }
    }

    var body: some View {
        content
            .navigationTitle("Search")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: shape.hasSideBar && !shape.isSpread ? .title : nil)
            #endif
            #if os(macOS)
            .toolbar(removing: .title)
            .macBar()
            .onChange(of: ask, initial: true) { _, ask in
                query = ask.text
                submit(ask.text)
            }
            #else
            // (always there: closed, iPhone Duo hid it above the page until that was pulled down)
            .searchable(text: $query, placement: shape.isSpread ? .automatic : .navigationBarDrawer(displayMode: .always), prompt: "Anime title")
            .onSubmit(of: .search) { submit(query) }
            #endif
            // cleared (or cancelled): back to the recent searches (the page lists them: as
            // suggestions too, they'd be there twice)
            .onChange(of: query) { _, text in if text.isEmpty { reset() } }
            .onAppear {
                if let test = UITesting.searchQuery, submittedQuery.isEmpty {
                    query = test
                    submit(test)
                }
            }
            .onChange(of: preferredSource) { regroup() }
            // TheTVDB's series coming in can join two cards into one
            .onChange(of: SeriesPosterStore.shared.series) { if !results.isEmpty { regroup() } }
    }

    @ViewBuilder
    private var content: some View {
        if submittedQuery.isEmpty || outcomes.isEmpty {
            idle
        } else if results.isEmpty, pending.isEmpty, failures.isEmpty {
            ContentUnavailableView.search(text: submittedQuery)
        } else if results.isEmpty, pending.isEmpty, failures.count == sources.count, let first = failures.first {
            ErrorStateView(error: first.error, source: first.source) { submit(submittedQuery) }
        } else {
            #if os(macOS)
            MacSearchResults(query: submittedQuery, hits: hits, pending: pending, failures: failures, caption: caption(for:), retry: retry)
            #else
            let layout = FoldGridLayout.posters(for: geometry, text: textSize)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    status
                        .padding(.horizontal, 20)
                    LazyVGrid(columns: layout.columns, alignment: .leading, spacing: 16) {
                        ForEach(hits) { hit in
                            NavigationLink(value: BrowseRoute.anime(hit.anime)) {
                                PosterCard(anime: hit.face, title: hit.title, caption: caption(for: hit))
                            }
                            .buttonStyle(PressedStyle())
                            .contextMenu { OpenInNewWindowButton(anime: hit.anime) }
                        }
                    }
                    .padding(.leading, layout.leadingInset)
                    .padding(.trailing, layout.trailingInset)
                }
                .padding(.vertical, 8)
            }
            .onGeometryChange(for: FoldGeometry.self) { FoldGeometry.read($0) } action: { geometry = $0 }
            #endif
        }
    }

    /// Sources still searching, and any that failed (with Verify/Retry).
    @ViewBuilder
    private var status: some View {
        if !pending.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Searching \(pending.map(\.name).formatted())…")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        ForEach(failures) { failure in
            SourceErrorRow(source: failure.source, error: failure.error, opensCheck: results.isEmpty && pending.isEmpty) {
                retry(failure.source)
            }
        }
    }

    #if os(iOS)
    /// Before you've typed: what you searched for lately, what everyone's watching, and the genres;
    /// unfolded, those on the page beside.
    @ViewBuilder
    private var idle: some View {
        Group {
            if shape.isSpread {
                Spread {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if !recents.isEmpty { recentSearches }
                            trending(across: recents.isEmpty ? 3 : 4, rows: 2)
                        }
                        .padding(.vertical, 4)
                        .padding(.trailing, -RowFit.margin) // (the hinge is margin enough)
                    }
                } trailing: {
                    TilePage(title: "Genres", categories: store.genres, across: 3, leading: 0)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if !recents.isEmpty { recentSearches }
                        trending(across: shape.isWide ? 5 : 3, rows: shape.isWide ? 1 : 2)
                        VStack(alignment: .leading, spacing: 12) {
                            SectionTitle(title: "Genres")
                            CategoryTiles(categories: store.genres, height: shape.isWide ? 84 : 62, across: shape.isWide ? 4 : 3)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .task { await store.loadHome() } // (kept from Home, as a rule)
    }

    @ViewBuilder
    private func trending(across: Int, rows: Int) -> some View {
        // (each series once, as on Home)
        let shows = SeriesFolding.fold(store.home?.sections.first { $0.category == .trending }?.items ?? [],
                                       series: SeriesPosterStore.shared.seriesKey(for:))
        if !shows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "Trending", destination: .category(.trending), isLarge: shape.isSpread)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RowFit.gap, alignment: .top), count: across), alignment: .leading, spacing: 14) {
                    ForEach(shows.prefix(max(min(rows, shows.count / across), 1) * across)) { item in // whole rows
                        NavigationLink(value: BrowseRoute.anime(item.anime)) {
                            PosterCard(anime: item.anime, title: item.seriesTitle ?? item.anime.title, caption: nil)
                        }
                        .buttonStyle(PressedStyle())
                        .contextMenu { OpenInNewWindowButton(anime: item.anime) }
                    }
                }
                .padding(.horizontal, RowFit.margin)
            }
        }
    }

    private var recentSearches: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(title: "Recent", isLarge: shape.isSpread)
                Spacer()
                Button("Clear") { withAnimation { recentStorage = "" } }
                    .font(.subheadline)
                    .padding(.trailing, 20)
                    .accessibilityLabel("Clear recent searches")
            }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(recents, id: \.self) { recent in
                        Button {
                            query = recent
                            submit(recent)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary).accessibilityHidden(true)
                                Text(recent).lineLimit(1)
                            }
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.fill.tertiary, in: .capsule)
                        }
                        .buttonStyle(PressedStyle())
                        .contextMenu {
                            Button("Remove", systemImage: "minus.circle", role: .destructive) {
                                withAnimation { recentStorage = recents.filter { $0 != recent }.joined(separator: "\n") }
                            }
                        }
                    }
                }
            }
            .contentMargins(.horizontal, RowFit.margin, for: .scrollContent)
            .scrollIndicators(.hidden)
        }
    }
    #else
    private var idle: some View { Color.clear }
    #endif

    /// How far you've got ("Season 2 · Episode 5" when that's a later season than the card
    /// shows); else what the series holds; else where it's available.
    private func caption(for hit: SeriesHit) -> String {
        if let entry = history.entry(for: hit.anime) {
            return [hit.continues, "Episode \(entry.lastEpisode)"].compactMap { $0 }.joined(separator: " · ")
        }
        if let summary = hit.summary { return summary }
        return hit.anime.sources.map(\.name).joined(separator: " · ")
    }

    /// Merges the sources' answers and folds each series into one result.
    private func regroup() {
        results = merged()
        // shows in history by every id they're known by, most recent first
        var watched: [String: Int] = [:]
        for (rank, entry) in history.entries.enumerated() {
            for id in [entry.anime.id] + entry.anime.links.map(\.id) where watched[id] == nil { watched[id] = rank }
        }
        let art = SeriesPosterStore.shared
        let tvdb = art.series
        hits = SeriesGrouping.group(results, index: series, query: submittedQuery, watched: { anime in
            ([anime.id] + anime.links.map(\.id)).compactMap { watched[$0] }.min()
        }, tvdb: { tvdb[Anime.matchKey($0.title)] })
        // every result's series artwork, with the MAL id the search matched (no asking AniList
        // again): the cards' posters, and TheTVDB's series, which joins cards that are one show
        if UserDefaults.standard.object(forKey: Prefs.seriesCovers) as? Bool ?? true {
            for anime in results {
                art.request(anime, malID: SeriesGrouping.show(for: anime, keys: anime.matchKeys, in: series)?.malID)
            }
        }
    }

    /// Searches every source at once; the grid fills in as each answers.
    private func submit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        submittedQuery = trimmed
        remember(trimmed)
        searchTask?.cancel()
        seriesTask?.cancel()
        outcomes = Dictionary(uniqueKeysWithValues: Source.allCases.map { ($0, SourceOutcome.loading) })
        results = []
        hits = []
        series = nil
        // usually in before the sources; until then (or if AniList is down) results aren't folded
        // by series, only dub listings are
        seriesTask = Task {
            let index = await SeriesGrouping.index(for: trimmed)
            guard !Task.isCancelled, trimmed == submittedQuery else { return }
            series = index
            regroup()
        }
        searchTask = Task {
            await withTaskGroup(of: (Source, SourceOutcome).self) { group in
                for source in Source.allCases {
                    group.addTask { (source, await Self.outcome(of: trimmed, in: source)) }
                }
                for await (source, outcome) in group {
                    guard !Task.isCancelled else { return }
                    record(outcome, for: source)
                }
            }
        }
    }

    private func reset() {
        searchTask?.cancel()
        seriesTask?.cancel()
        submittedQuery = ""
        outcomes = [:]
        results = []
        hits = []
        series = nil
    }

    private func retry(_ source: Source) {
        let text = submittedQuery
        guard !text.isEmpty else { return }
        record(.loading, for: source)
        Task {
            let outcome = await Self.outcome(of: text, in: source)
            guard text == submittedQuery else { return }
            record(outcome, for: source)
        }
    }

    private func record(_ outcome: SourceOutcome, for source: Source) {
        outcomes[source] = outcome
        regroup()
    }

    @concurrent
    private static func outcome(of query: String, in source: Source) async -> SourceOutcome {
        do {
            return .loaded(try await Catalog.search(query, in: source))
        } catch {
            return .failed(ProviderError(error))
        }
    }

    private func remember(_ text: String) {
        var list = recents.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
        list.insert(text, at: 0)
        recentStorage = list.prefix(8).joined(separator: "\n")
    }
}
