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
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("Schedule", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 340)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .accessibilityIdentifier("schedule.mode")

                switch mode {
                case .week: WeekSchedule(refreshes: refreshes)
                case .seasons: SeasonChart(refreshes: refreshes)
                }
            }
            .padding(.vertical, 8)
        }
        .refreshable {
            refreshes += 1
            try? await Task.sleep(for: .milliseconds(700)) // the spinner stays long enough to be seen
        }
        .navigationTitle("Schedule")
    }
}

// MARK: - This week

/// The shows airing now, a weekday at a time from today, in time order: each with its next
/// episode and when it airs (or, today, how long until it does).
private struct WeekSchedule: View {
    let refreshes: Int
    @State private var listings: [AnimeSchedule.Listing] = []
    @State private var phase: LoadPhase = .idle
    /// What the listings were loaded for: another day, or a pull to refresh, loads them again.
    @State private var loadedFor: String?
    /// The last pull to refresh that's been answered.
    @State private var refreshed = 0
    @State private var retries = 0
    @Environment(\.scenePhase) private var scenePhase
    @State private var day = 0
    @Environment(\.isWideLayout) private var isWide

    var body: some View {
        let week = AnimeSchedule.week(listings)
        VStack(alignment: .leading, spacing: 14) {
            dayPicker(week)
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
            } else if week.indices.contains(day), week[day].listings.isEmpty {
                Text(day < 2 ? "Nothing airs \(week[day].name.lowercased())." : "Nothing airs on \(week[day].name).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else if week.indices.contains(day) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: isWide ? 2 : 1),
                          alignment: .leading, spacing: 4) {
                    ForEach(week[day].listings) { listing in
                        NavigationLink(value: BrowseRoute.listing(listing.entry)) {
                            ScheduleRow(listing: listing, isToday: day == 0)
                        }
                        .buttonStyle(PressedStyle())
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .task(id: "\(refreshes)|\(retries)|\(scenePhase == .active)") {
            let wanted = "\(Calendar.current.startOfDay(for: .now).timeIntervalSince1970)|\(refreshes)"
            guard loadedFor != wanted || listings.isEmpty else { return }
            await load(for: wanted, fresh: refreshes != refreshed)
        }
    }

    /// Today and the six days after it, each with how many shows air then.
    private func dayPicker(_ week: [AnimeSchedule.Day]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(week.enumerated()), id: \.element.id) { index, entry in
                    let isSelected = index == day
                    Button { withAnimation(.smooth(duration: 0.2)) { day = index } } label: {
                        VStack(spacing: 2) {
                            Text(entry.short)
                                .font(.subheadline.weight(.semibold))
                            Text(listings.isEmpty ? " " : "\(entry.listings.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                        }
                        .frame(minWidth: 52)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 10)
                        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary),
                                    in: .rect(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressedStyle())
                    .accessibilityLabel("\(entry.name), \(entry.listings.count) shows")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollIndicators(.hidden)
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

/// An airing show: its poster, the series' name, the season and the episode next to air, and
/// when (today, how long until; or that today's has aired).
private struct ScheduleRow: View {
    let listing: AnimeSchedule.Listing
    let isToday: Bool

    /// Today, but its next episode is a week off: today's has aired.
    private var airedToday: Bool { isToday && AnimeSchedule.hasAired(listing) }

    private var caption: String {
        var parts: [String] = []
        if let season = SeriesGrouping.seasonLabel(Anime(id: "", title: listing.title), show: nil) { parts.append(season) }
        if let episode = listing.nextEpisode {
            parts.append(airedToday ? "Episode \(max(episode - 1, 1)) aired" : "Episode \(episode)")
        }
        return parts.joined(separator: " · ")
    }

    /// "in 3h", "in 25m" for an episode airing today.
    private var countdown: String? {
        guard isToday, !airedToday, let airing = listing.nextAiring else { return nil }
        let minutes = Int(airing.timeIntervalSinceNow / 60)
        guard minutes > 0 else { return "airing" }
        return minutes < 60 ? "in \(minutes)m" : "in \(minutes / 60)h"
    }

    var body: some View {
        HStack(spacing: 14) {
            PosterImage(anime: listing.anime, cornerRadius: 8)
                .frame(width: 50, height: 75)
            VStack(alignment: .leading, spacing: 4) {
                Text(SeriesFolding.seriesTitle(listing.title))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                if let airing = listing.nextAiring {
                    Text(airing.formatted(date: .omitted, time: .shortened))
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(airedToday ? .secondary : .primary)
                }
                if let countdown {
                    Text(countdown)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tint)
                }
            }
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("schedule.show")
    }
}

// MARK: - Seasons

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
            header
            Picker("Kind", selection: $kind) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 280)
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
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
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

    /// "‹  Fall 2026 ⌄  ›": the season before and after, or any season from the menu.
    private var header: some View {
        HStack(spacing: 12) {
            Button { move(by: -1) } label: {
                Image(systemName: "chevron.left")
                    .font(.headline)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Previous season")

            Menu {
                Picker("Season", selection: $season) {
                    ForEach(AnimeSchedule.Season.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Year", selection: $year) {
                    ForEach((1990...latest.year).reversed(), id: \.self) { Text(String($0)).tag($0) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text("\(season.label) \(String(year))")
                        .font(.title3.bold())
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("schedule.season")

            Button { move(by: 1) } label: {
                Image(systemName: "chevron.right")
                    .font(.headline)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .disabled(atLatest)
            .accessibilityLabel("Next season")
        }
        .padding(.horizontal, 20)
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
