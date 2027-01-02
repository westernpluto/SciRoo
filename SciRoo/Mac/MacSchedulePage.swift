#if os(macOS)
import SwiftUI

/// What's on: the week as a board, a column a day; or any season's shows.
struct MacSchedulePage: View {
    private enum Mode: String, CaseIterable { case week = "This Week", seasons = "Seasons" }
    @SceneStorage("schedule.mode") private var mode: Mode = .week
    @State private var refreshes = 0

    var body: some View {
        Group {
            switch mode {
            case .week: WeekBoard(refreshes: refreshes)
            case .seasons: SeasonBoard(refreshes: refreshes)
            }
        }
        .navigationTitle("Schedule")
        .toolbar(removing: .title)
        .macBar {
            ToolbarItem(placement: .primaryAction) {
                Picker("Show", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            }
        }
        .reloads {
            refreshes += 1
            try? await Task.sleep(for: .milliseconds(700))
        }
    }
}

// MARK: - The week

private struct WeekBoard: View {
    let refreshes: Int
    @State private var listings: [AnimeSchedule.Listing] = []
    @State private var phase: LoadPhase = .idle
    @State private var loadedFor: String?
    @State private var refreshed = 0
    @State private var retries = 0
    @State private var width: CGFloat = 1020
    @Environment(\.scenePhase) private var scenePhase

    /// A day's width: seven of them across the window, and no less than this (then they scroll).
    private var column: CGFloat { max((width - MacMetrics.margin * 2 - 6 * 12) / 7, 124) }

    var body: some View {
        Group {
            if listings.isEmpty {
                switch phase {
                case .failed(let error): ListErrorView(error: error) { retries += 1 }
                case .loaded: ContentUnavailableView("Nothing Airing", systemImage: "calendar", description: Text("AniList lists nothing airing right now."))
                case .idle, .loading: ProgressView()
                }
            } else {
                board
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width.settled } action: { width = $0 }
        .task(id: "\(refreshes)|\(retries)|\(scenePhase == .active)") {
            let wanted = "\(Calendar.current.startOfDay(for: .now).timeIntervalSince1970)|\(refreshes)"
            guard loadedFor != wanted || listings.isEmpty else { return }
            await load(for: wanted, fresh: refreshes != refreshed)
        }
    }

    private var board: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                MacPageTitle(title: "Schedule", detail: "In your time zone").padding(.horizontal, MacMetrics.margin)
                TimelineView(.everyMinute) { context in
                    if let next = AnimeSchedule.next(listings, after: context.date) { NextUp(listing: next, now: context.date) }
                }
                .padding(.horizontal, MacMetrics.margin)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(AnimeSchedule.week(listings).enumerated()), id: \.element.id) { offset, day in
                            DayColumn(day: day, offset: offset).frame(width: column)
                        }
                    }
                    .padding(.horizontal, MacMetrics.margin)
                    .padding(.vertical, 8)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
            }
            .padding(.top, 8)
            .padding(.bottom, 32)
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

/// The next episode of all to air, and how long until it does.
private struct NextUp: View {
    let listing: AnimeSchedule.Listing
    let now: Date
    @State private var isUnder = false

    var body: some View {
        let anime = listing.anime, store = SeriesPosterStore.shared
        NavigationLink(value: BrowseRoute.listing(listing.entry)) {
            ZStack(alignment: .leading) {
                Color.black
                Color.clear.overlay { RemoteImage(url: store.fanart(for: anime) ?? (store.isWaiting(for: anime) ? nil : listing.cover)) { Color.clear } failure: { Color.clear } }.clipped()
                LinearGradient(colors: [.black.opacity(0.82), .black.opacity(0.25)], startPoint: .leading, endPoint: .trailing)
                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("UP NEXT").font(.system(size: 10.5, weight: .bold)).kerning(0.8).foregroundStyle(.white.opacity(0.7))
                        Text(SeriesFolding.seriesTitle(listing.title)).font(.system(size: 20, weight: .bold)).lineLimit(1)
                        if let airing = listing.nextAiring {
                            Text([listing.nextEpisode.map { "Episode \($0)" }, AnimeSchedule.when(airing, now: now)].compactMap { $0 }.joined(separator: "  ·  "))
                                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if let airing = listing.nextAiring {
                        Text(AnimeSchedule.countdown(to: airing, now: now))
                            .font(.system(size: 15, weight: .bold).monospacedDigit())
                            .padding(.horizontal, 16).frame(height: 36)
                            .background(.white.opacity(0.2), in: .capsule)
                            .contentTransition(.numericText())
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
            }
            .frame(height: 104)
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .modifier(ArtEdge(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .scaleEffect(isUnder ? 1.006 : 1)
        .shadow(color: .black.opacity(isUnder ? 0.25 : 0.1), radius: isUnder ? 14 : 4, y: isUnder ? 7 : 2)
        .animation(.easeOut(duration: 0.18), value: isUnder)
        .onPointer { isUnder = $0 }
        .task(id: anime.title) { store.request(anime) }
    }
}

/// A day: its name and date, then what airs on it in time order.
private struct DayColumn: View {
    let day: AnimeSchedule.Day
    let offset: Int

    var body: some View {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now, isToday = offset == 0
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(.system(size: 11, weight: .bold)).kerning(0.5)
                    .foregroundStyle(isToday ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                Text(date.formatted(.dateTime.day()))
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(isToday ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .frame(minWidth: 26, minHeight: 26)
                    .background { if isToday { Circle().fill(.tint) } }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Divider()
            if day.listings.isEmpty {
                Text("Nothing").font(.system(size: 12)).foregroundStyle(.tertiary)
            }
            ForEach(day.listings) { Airing(listing: $0, isToday: isToday) }
        }
    }
}

private struct Airing: View {
    let listing: AnimeSchedule.Listing
    let isToday: Bool
    @State private var isUnder = false

    var body: some View {
        let anime = listing.anime, store = SeriesPosterStore.shared
        let isOut = isToday && AnimeSchedule.hasAired(listing)
        let episode = listing.nextEpisode.map { isOut ? $0 - 1 : $0 }
        NavigationLink(value: BrowseRoute.listing(listing.entry)) {
            VStack(alignment: .leading, spacing: 7) {
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        RemoteImage(url: store.fanart(for: anime).map(SeriesPosters.thumbnail) ?? (store.isWaiting(for: anime) ? nil : listing.cover)) {
                            Rectangle().fill(.fill.tertiary)
                        } failure: { MonogramArtwork(title: listing.title) }
                    }
                    .clipShape(.rect(cornerRadius: 8, style: .continuous))
                    .modifier(ArtEdge(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        if isOut { Image(systemName: "checkmark").font(.system(size: 8, weight: .black)) }
                        if let airing = listing.nextAiring { Text(airing.formatted(date: .omitted, time: .shortened)) }
                    }
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isToday && !isOut ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    Text(SeriesFolding.seriesTitle(listing.title)).font(.system(size: 12.5, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                    if let episode, episode > 0 { Text(isOut ? "Episode \(episode) is out" : "Episode \(episode)").font(.system(size: 11)).foregroundStyle(.secondary) }
                }
            }
            .padding(7)
            .background(.primary.opacity(isUnder ? 0.08 : 0), in: .rect(cornerRadius: 12, style: .continuous))
            .padding(-7)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: isUnder)
        .onPointer { isUnder = $0 }
        .help(listing.title)
        .contextMenu { ShowActions(anime: anime) }
        .task(id: anime.title) { store.request(anime) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Seasons

private struct SeasonBoard: View {
    let refreshes: Int
    @State private var season = AnimeSchedule.Season.of(.now).season
    @State private var year = AnimeSchedule.Season.of(.now).year
    @State private var kind: Discover.Kind = .all
    @State private var listings: [AnimeSchedule.Listing] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var phase: LoadPhase = .idle
    @State private var isLoadingMore = false
    @State private var retries = 0
    @State private var loadedFor: String?

    /// The one after this one at the latest.
    private var latest: (season: AnimeSchedule.Season, year: Int) {
        let now = AnimeSchedule.Season.of(.now)
        return now.season.moved(by: 1, year: now.year)
    }
    private var isLatest: Bool { season == latest.season && year == latest.year }

    private func includes(_ format: String?) -> Bool {
        switch kind {
        case .all: true
        case .tv: ["TV", "TV_SHORT", "ONA"].contains(format ?? "")
        case .movies: format == "MOVIE"
        }
    }

    var body: some View {
        let shown = listings.filter { includes($0.format) }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    Image(systemName: season.symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 38, height: 38).background(season.color.gradient, in: .circle)
                    MacPageTitle(title: "\(season.label) \(String(year))")
                    Picker("Kind", selection: $kind) { ForEach(Discover.Kind.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Picker("Season", selection: $season) { ForEach(AnimeSchedule.Season.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden().fixedSize()
                    Picker("Year", selection: $year) { ForEach((1990...latest.year).reversed(), id: \.self) { Text(String($0)).tag($0) } }.labelsHidden().fixedSize()
                    ControlGroup {
                        Button("Season Before", systemImage: "chevron.left") { move(by: -1) }
                        Button("Season After", systemImage: "chevron.right") { move(by: 1) }.disabled(isLatest)
                    }
                    .fixedSize()
                }
                if listings.isEmpty {
                    switch phase {
                    case .failed(let error): ListErrorView(error: error) { retries += 1 }.frame(maxWidth: .infinity, minHeight: 340)
                    case .loaded: ContentUnavailableView("Nothing Listed", systemImage: "calendar", description: Text("AniList lists nothing for \(season.label) \(String(year))."))
                    case .idle, .loading: MacPosterPlaceholders()
                    }
                } else {
                    LazyVGrid(columns: MacMetrics.posters, alignment: .leading, spacing: 26) {
                        ForEach(shown) { listing in
                            MacPoster(anime: listing.anime, title: SeriesFolding.seriesTitle(listing.title), caption: listing.formatCaption, route: .listing(listing.entry))
                                .onAppear { if listing.id == shown.last?.id { Task { await loadMore() } } }
                        }
                    }
                    if isLoadingMore { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                }
            }
            .padding(.horizontal, MacMetrics.margin)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .onChange(of: year) { if (year, AnimeSchedule.Season.allCases.firstIndex(of: season)!) > (latest.year, AnimeSchedule.Season.allCases.firstIndex(of: latest.season)!) { season = latest.season } }
        .onChange(of: season) { if (year, AnimeSchedule.Season.allCases.firstIndex(of: season)!) > (latest.year, AnimeSchedule.Season.allCases.firstIndex(of: latest.season)!) { year = latest.year - (latest.season == .winter ? 1 : 0) } }
        // (a kind that hides everything so far: on to the next page for some)
        .task(id: "\(kind.rawValue)|\(page)") { if !listings.isEmpty, hasMore, !listings.contains(where: { includes($0.format) }) { await loadMore() } }
        .task(id: "\(season.rawValue)-\(year)|\(refreshes)|\(retries)") {
            let wanted = "\(season.rawValue)-\(year)|\(refreshes)"
            guard loadedFor != wanted || listings.isEmpty else { return }
            await load(wanted, fresh: loadedFor?.hasPrefix("\(season.rawValue)-\(year)|") == true)
        }
    }

    private func move(by steps: Int) { (season, year) = season.moved(by: steps, year: year) }

    private func load(_ wanted: String, fresh: Bool) async {
        listings = []
        page = 0
        phase = .loading
        loadedFor = wanted
        do {
            let found = try await AnimeSchedule.season(season, year: year, fresh: fresh)
            guard loadedFor == wanted else { return }
            listings = found.listings
            page = 1
            hasMore = found.hasMore
            phase = .loaded
        } catch is CancellationError {
        } catch {
            if loadedFor == wanted { phase = .failed(ProviderError(error)) }
        }
    }

    private func loadMore() async {
        guard hasMore, !isLoadingMore, page > 0 else { return }
        let asked = loadedFor
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let more = try? await AnimeSchedule.season(season, year: year, page: page + 1), asked == loadedFor else { return }
        let known = Set(listings.map(\.id))
        listings += more.listings.filter { !known.contains($0.id) }
        page += 1
        hasMore = more.hasMore
    }
}
#endif
