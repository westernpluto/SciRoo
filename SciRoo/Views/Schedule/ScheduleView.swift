import SwiftUI

/// What's on: this week's airing shows by the day they air, and any season's anime. From
/// AniList; a show opens on the sources like any other.
struct ScheduleView: View {
    nonisolated enum Mode: String, CaseIterable, Identifiable, Sendable {
        case week = "This Week", seasons = "Seasons"
        var id: String { rawValue }
    }

    @State private var mode: Mode
    /// Bumped by pulling to refresh.
    @State private var refreshes = 0

    init(mode: Mode = .week) {
        _mode = State(initialValue: mode)
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("Schedule", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 340)
                    .padding(.horizontal, 20)
                    .accessibilityIdentifier("schedule.mode")

                    switch mode {
                    case .week: WeekSchedule(refreshes: refreshes) { day in withAnimation(.smooth(duration: 0.4)) { reader.scrollTo(day, anchor: .top) } }
                    case .seasons: SeasonChart(refreshes: refreshes)
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .refreshable {
            refreshes += 1
            try? await Task.sleep(for: .milliseconds(700)) // the spinner stays long enough to be seen
        }
        .navigationTitle("Schedule")
    }
}

// MARK: - This week

/// The week ahead at a glance: what's on next, the days with how much airs on each (tap one to go
/// to it), then each day's shows in time order, their posters with when they air.
private struct WeekSchedule: View {
    let refreshes: Int
    let go: (Int) -> Void
    @State private var listings: [AnimeSchedule.Listing] = []
    @State private var phase: LoadPhase = .idle
    /// What the listings were loaded for: another day, or a pull to refresh, loads them again.
    @State private var loadedFor: String?
    /// The last pull to refresh that's been answered.
    @State private var refreshed = 0
    @State private var retries = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isWideLayout) private var isWide

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            if listings.isEmpty {
                switch phase {
                case .failed(let error):
                    ListErrorView(error: error) { retries += 1 }
                        .frame(minHeight: 300)
                case .loaded:
                    ContentUnavailableView("Nothing Airing", systemImage: "calendar",
                                           description: Text("AniList lists nothing airing right now."))
                case .idle, .loading:
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                }
            } else {
                // (what's next, and how long until it, by the minute)
                TimelineView(.everyMinute) { context in
                    if let next = AnimeSchedule.next(listings, after: context.date) {
                        NavigationLink(value: BrowseRoute.listing(next.entry)) { NextUpCard(listing: next, now: context.date) }
                            .buttonStyle(PressedStyle())
                    }
                }
                .padding(.horizontal, 20)
                let week = AnimeSchedule.week(listings)
                WeekStrip(week: week, go: go).padding(.horizontal, 20)
                ForEach(Array(week.enumerated()), id: \.element.id) { offset, day in
                    if !day.listings.isEmpty { AiringDay(day: day, offset: offset).id(day.weekday) }
                }
            }
        }
        .task(id: "\(refreshes)|\(retries)|\(scenePhase == .active)") {
            let wanted = "\(Calendar.current.startOfDay(for: .now).timeIntervalSince1970)|\(refreshes)"
            guard loadedFor != wanted || listings.isEmpty else { return }
            await load(for: wanted, fresh: refreshes != refreshed)
        }
    }

    private func load(for wanted: String, fresh: Bool) async {
        if listings.isEmpty { phase = .loading }
        do {
            listings = try await AnimeSchedule.airing(fresh: fresh)
            loadedFor = wanted
            refreshed = refreshes
            phase = .loaded
        } catch is CancellationError {
        } catch {
            phase = .failed(ProviderError(error))
        }
    }
}

/// The next episode to air, across the page: its series' art, when, and how long until then.
private struct NextUpCard: View {
    let listing: AnimeSchedule.Listing
    let now: Date
    @Environment(\.isWideLayout) private var isWide

    var body: some View {
        let anime = listing.anime
        let store = SeriesPosterStore.shared
        let art = store.fanart(for: anime) ?? (store.isWaiting(for: anime) ? nil : store.poster(for: anime) ?? anime.poster)
        RemoteImage(url: art) { Rectangle().fill(.fill.tertiary) } failure: { MonogramArtwork(title: listing.title) }
            .frame(height: isWide ? 230 : 200)
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.1), location: 0), .init(color: .black.opacity(0.35), location: 0.45), .init(color: .black.opacity(0.85), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Next Up", systemImage: "clock.fill").font(.subheadline.weight(.bold)).labelIconToTitleSpacing(5)
                        Text(SeriesFolding.seriesTitle(listing.title))
                            .font(isWide ? .title.weight(.heavy) : .title2.weight(.heavy))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let airing = listing.nextAiring {
                            Text([listing.nextEpisode.map { "Episode \($0)" }, AnimeSchedule.when(airing, now: now)].compactMap { $0 }.joined(separator: " · "))
                                .font(.subheadline.weight(.medium))
                                .opacity(0.85)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if isWide { countdown }
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 6, y: 1)
                .padding(18)
            }
            .overlay(alignment: .topTrailing) {
                if !isWide { countdown.padding(14) } // (no room for it beside the words)
            }
            .clipShape(.rect(cornerRadius: 22, style: .continuous))
            .modifier(ArtEdge(cornerRadius: 22))
            .contentShape(.rect(cornerRadius: 22))
            .hoverEffect()
            .task(id: anime.title) { store.request(anime) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("schedule.next")
    }

    @ViewBuilder
    private var countdown: some View {
        if let airing = listing.nextAiring {
            Text(AnimeSchedule.countdown(to: airing, now: now))
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(isWide ? AnyShapeStyle(.white.opacity(0.2)) : AnyShapeStyle(.black.opacity(0.5)), in: .capsule)
                .fixedSize()
        }
    }
}

/// The days as a calendar's week: its name, its date and how many shows, today's filled in.
private struct WeekStrip: View {
    let week: [AnimeSchedule.Day]
    let go: (Int) -> Void
    @Environment(\.isWideLayout) private var isWide

    var body: some View {
        HStack(spacing: isWide ? 10 : 6) {
            ForEach(Array(week.enumerated()), id: \.element.id) { offset, day in
                let isToday = offset == 0, count = day.listings.count
                let date = Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
                Button { go(day.weekday) } label: {
                    VStack(spacing: 3) {
                        Text(date.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(isToday ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                        Text(date.formatted(.dateTime.day())).font(.title3.weight(.bold).monospacedDigit())
                        Text(isWide ? (count == 1 ? "1 show" : "\(count) shows") : "\(count)")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(isToday ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                    }
                    .foregroundStyle(isToday ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(isToday ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary), in: .rect(cornerRadius: 14, style: .continuous))
                    .opacity(count == 0 ? 0.45 : 1)
                }
                .buttonStyle(PressedStyle())
                .disabled(count == 0)
                .accessibilityLabel("\(day.name), \(count) shows")
                .accessibilityIdentifier("schedule.day")
            }
        }
    }
}

/// A day's shows along a row.
private struct AiringDay: View {
    let day: AnimeSchedule.Day
    let offset: Int
    @Environment(\.isWideLayout) private var isWide

    var body: some View {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(day.name).font(.title3.bold())
                Text(date.formatted(.dateTime.month(.wide).day())).font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(day.listings) { listing in
                        NavigationLink(value: BrowseRoute.listing(listing.entry)) {
                            AiringCard(listing: listing, isToday: offset == 0, width: isWide ? 150 : 124)
                        }
                        .buttonStyle(PressedStyle())
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }
}

/// An airing show: its poster with the time on it, the series' name, the episode, and today how
/// long until it's on, or that it has been.
private struct AiringCard: View {
    let listing: AnimeSchedule.Listing
    let isToday: Bool
    let width: CGFloat

    /// Today, but its next episode is a week off: today's has aired.
    private var hasAired: Bool { isToday && AnimeSchedule.hasAired(listing) }

    private var caption: String {
        guard let episode = listing.nextEpisode else { return "New episode" }
        if hasAired { return "Episode \(max(episode - 1, 1)) is out" }
        guard isToday, let airing = listing.nextAiring else { return "Episode \(episode)" }
        return "Episode \(episode) · \(AnimeSchedule.countdown(to: airing, now: .now))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PosterImage(anime: listing.anime, cornerRadius: 12)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    if let airing = listing.nextAiring {
                        HStack(spacing: 4) {
                            if hasAired { Image(systemName: "checkmark").font(.system(size: 9, weight: .black)) }
                            Text(hasAired ? "Aired" : airing.formatted(date: .omitted, time: .shortened))
                        }
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(.black.opacity(0.68), in: .capsule)
                        .padding(8)
                    }
                }
            Text(SeriesFolding.seriesTitle(listing.title))
                .font(.footnote.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            Text(caption)
                .font(.caption2.weight(.medium))
                .foregroundStyle(isToday && !hasAired ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .lineLimit(1)
        }
        .frame(width: width)
        .contentShape(.rect)
        .hoverEffect()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("schedule.show")
    }
}

// MARK: - Seasons

extension AnimeSchedule.Season {
    var symbol: String {
        switch self {
        case .winter: "snowflake"
        case .spring: "camera.macro"
        case .summer: "sun.max.fill"
        case .fall: "leaf.fill"
        }
    }

    var color: Color {
        switch self {
        case .winter: Color(hue: 0.57, saturation: 0.6, brightness: 0.88)
        case .spring: Color(hue: 0.93, saturation: 0.45, brightness: 0.93)
        case .summer: Color(hue: 0.11, saturation: 0.8, brightness: 0.95)
        case .fall: Color(hue: 0.05, saturation: 0.72, brightness: 0.88)
        }
    }
}

/// A season's anime, most popular first: any season back to 1990, a page of 50 at a time.
private struct SeasonChart: View {
    nonisolated enum Kind: String, CaseIterable, Identifiable, Sendable {
        case all = "All", tv = "TV", movies = "Movies"
        var id: String { rawValue }

        func includes(_ format: String?) -> Bool {
            switch self {
            case .all: true
            case .tv: ["TV", "TV_SHORT", "ONA"].contains(format ?? "")
            case .movies: format == "MOVIE"
            }
        }
    }

    let refreshes: Int
    @State private var season: AnimeSchedule.Season
    @State private var year: Int
    @State private var kind: Kind = .all
    @State private var listings: [AnimeSchedule.Listing] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var phase: LoadPhase = .idle
    @State private var loadingMore = false
    @State private var moreFailed = false
    /// Counts the seasons asked for: a page that comes back after another was picked is dropped.
    @State private var generation = 0
    @State private var retries = 0
    @State private var loadedFor: String?
    /// The last pull to refresh, and whether this season's pages are being asked for again for it.
    @State private var refreshed = 0
    @State private var isFresh = false
    @Environment(\.isWideLayout) private var isWide
    @State private var geometry = FoldGeometry()

    /// This season, and the one after it (announced shows) at the latest.
    private let latest: (season: AnimeSchedule.Season, year: Int)

    init(refreshes: Int) {
        self.refreshes = refreshes
        let now = AnimeSchedule.Season.of(.now)
        _season = State(initialValue: now.season)
        _year = State(initialValue: now.year)
        latest = now.season.moved(by: 1, year: now.year)
    }

    private var atLatest: Bool { season == latest.season && year == latest.year }

    var body: some View {
        let shown = listings.filter { kind.includes($0.format) }
        let layout = FoldGridLayout.make(for: geometry, minCellWidth: 104, spacing: 14, margin: 20, maxColumns: 8)
        VStack(alignment: .leading, spacing: 16) {
            let bar = isWide ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            bar {
                header
                if isWide { Spacer(minLength: 0) }
                Picker("Kind", selection: $kind) {
                    ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)
            }
            .padding(.horizontal, 20)

            if listings.isEmpty {
                switch phase {
                case .failed(let error):
                    ListErrorView(error: error) { retries += 1 }
                        .frame(minHeight: 300)
                case .loaded:
                    ContentUnavailableView("Nothing Listed", systemImage: "calendar",
                                           description: Text("AniList lists nothing for \(season.label) \(String(year))."))
                case .idle, .loading:
                    PosterPlaceholders(layout: layout)
                }
            } else {
                LazyVGrid(columns: layout.columns, alignment: .leading, spacing: 20) {
                    ForEach(shown) { listing in
                        NavigationLink(value: BrowseRoute.listing(listing.entry)) {
                            PosterCard(anime: listing.anime, title: SeriesFolding.seriesTitle(listing.title),
                                       caption: caption(listing))
                        }
                        .buttonStyle(PressedStyle())
                        .onAppear {
                            if listing.id == shown.last?.id { Task { await loadMore() } }
                        }
                    }
                }
                .padding(.leading, layout.leadingInset)
                .padding(.trailing, layout.trailingInset)
                if shown.isEmpty, !hasMore {
                    Text("No \(kind == .movies ? "movies" : "TV shows") in \(season.label) \(String(year)).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else if moreFailed {
                    Button("Load More", systemImage: "arrow.clockwise") { Task { await loadMore() } }
                        .buttonStyle(.glass)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                } else if loadingMore {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
                }
            }
        }
        // a filter that hides everything loaded so far: on to the next page for some
        .task(id: "\(kind.rawValue)|\(page)|\(loadingMore)") {
            if !listings.isEmpty, hasMore, !loadingMore, !moreFailed, !listings.contains(where: { kind.includes($0.format) }) {
                await loadMore()
            }
        }
        .onGeometryChange(for: FoldGeometry.self) { FoldGeometry.read($0) } action: { geometry = $0 }
        .task(id: "\(season.rawValue)-\(year)|\(refreshes)|\(retries)") {
            // (not each time the screen comes back into view)
            let wanted = "\(season.rawValue)-\(year)|\(refreshes)"
            guard loadedFor != wanted || listings.isEmpty else { return }
            loadedFor = wanted
            isFresh = refreshes != refreshed
            refreshed = refreshes
            await loadFirst()
        }
    }

    /// "❄ Winter 2027 ⌄   ‹ ›": any season from the menu, or the one before and after.
    private var header: some View {
        HStack(spacing: 12) {
            Menu {
                Picker("Season", selection: $season) {
                    ForEach(AnimeSchedule.Season.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
                Picker("Year", selection: $year) {
                    ForEach((1990...latest.year).reversed(), id: \.self) { Text(String($0)).tag($0) }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: season.symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(season.color.gradient, in: .circle)
                    Text("\(season.label) \(String(year))")
                        .font(.title2.weight(.heavy))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .fixedSize()
            }
            .tint(.primary)
            .accessibilityIdentifier("schedule.season")
            if !isWide { Spacer(minLength: 0) }
            HStack(spacing: 0) {
                step("Previous season", "chevron.left", by: -1)
                Divider().frame(height: 18)
                step("Next season", "chevron.right", by: 1).disabled(atLatest)
            }
            .background(.fill.tertiary, in: .capsule)
        }
    }

    private func step(_ name: String, _ symbol: String, by steps: Int) -> some View {
        Button { move(by: steps) } label: {
            Image(systemName: symbol).font(.subheadline.weight(.bold)).frame(width: 44, height: 38).contentShape(.rect)
        }
        .buttonStyle(ToolButtonStyle())
        .foregroundStyle(.primary)
        .accessibilityLabel(name)
    }

    /// "Season 3 · TV · 10 eps", "Movie".
    private func caption(_ listing: AnimeSchedule.Listing) -> String {
        let season = SeriesGrouping.seasonLabel(Anime(id: "", title: listing.title), show: nil)
        return ([season] + [listing.formatCaption]).compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func move(by steps: Int) {
        let next = season.moved(by: steps, year: year)
        guard next.year >= 1990, !(next.year > latest.year || (next.year == latest.year && seasonIndex(next.season) > seasonIndex(latest.season)))
        else { return }
        season = next.season
        year = next.year
    }

    private func seasonIndex(_ season: AnimeSchedule.Season) -> Int {
        AnimeSchedule.Season.allCases.firstIndex(of: season) ?? 0
    }

    private func loadFirst() async {
        generation += 1
        listings = []
        page = 0
        hasMore = true
        loadingMore = false
        phase = .loading
        await loadMore()
    }

    private func loadMore() async {
        guard hasMore, !loadingMore else { return }
        let asked = generation
        loadingMore = page > 0
        moreFailed = false
        defer { if asked == generation { loadingMore = false } }
        do {
            let next = try await AnimeSchedule.season(season, year: year, page: page + 1, fresh: isFresh)
            guard asked == generation else { return } // another season picked meanwhile
            let known = Set(listings.map(\.id))
            listings += next.listings.filter { !known.contains($0.id) }
            page += 1
            hasMore = next.hasMore
            phase = .loaded
        } catch is CancellationError {
        } catch {
            guard asked == generation else { return }
            if listings.isEmpty { phase = .failed(ProviderError(error)) } else { moreFailed = true }
        }
    }
}

// MARK: - Opening one

/// A show from the schedule (or a season chart), found on the sources (in history first, then
/// by its titles, else by its MAL id from its episode guide), then its page.
struct ListingDestination: View {
    let entry: ShowInfo.Entry
    @Environment(HistoryStore.self) private var history
    @State private var found: Anime?
    @State private var searched = false

    var body: some View {
        Group {
            if let found {
                AnimeDetailView(anime: found)
            } else if searched {
                ContentUnavailableView("Not Found", systemImage: "magnifyingglass",
                                       description: Text("No source lists \(entry.title) yet."))
                    .navigationTitle(entry.title)
                    .accessibilityIdentifier("listing.notfound")
            } else {
                // the show's poster (the one just tapped) while it's found on the sources
                VStack(spacing: 20) {
                    PosterImage(anime: Anime(id: "anilist:\(entry.anilistID)", title: entry.title, malID: entry.malID,
                                             poster: entry.cover, altTitles: entry.altTitles), cornerRadius: 14)
                        .frame(width: 150, height: 225)
                        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                    ProgressView()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(entry.title)
                .navigationBarTitleDisplayMode(.inline)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Finding \(entry.title)")
                .accessibilityIdentifier("listing.finding")
            }
        }
        .task {
            guard found == nil else { return }
            // its page's info and art meanwhile, so the page opens whole
            if let malID = entry.malID { Task { await Catalog.warmSeason(malID: malID) } }
            if var show = await SeasonFinder.find(entry, in: history) {
                if show.poster == nil { show.poster = entry.cover }
                found = show
            }
            searched = true
        }
    }
}
