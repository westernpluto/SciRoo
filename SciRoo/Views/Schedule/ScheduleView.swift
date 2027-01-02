#if os(iOS)
import SwiftUI

/// What's on: this week's airing shows by the day they air, and any season's anime. From
/// AniList; a show opens on the sources like any other.
struct ScheduleView: View {
    nonisolated enum Mode: String, CaseIterable, Identifiable, Sendable {
        case week = "This Week", seasons = "Seasons"
        var id: String { rawValue }
    }

    @State private var mode: Mode
    @State private var week = AiringWeek()
    /// Bumped by pulling to refresh the seasons.
    @State private var refreshes = 0
    @Environment(\.screenShape) private var shape
    @Environment(\.scenePhase) private var scenePhase

    init(mode: Mode = .week) {
        _mode = State(initialValue: mode)
    }

    var body: some View {
        Group {
            if shape.isSpread, mode == .week {
                WeekSpread(week: week) { picker }
            } else {
                column
            }
        }
        .pageTitle("Schedule")
        .toolbar {
            // (the bar along the top, where there is one, has room for it)
            if !shape.hasSideBar { ToolbarItem(placement: .principal) { picker.frame(width: 260) } }
        }
        .task(id: "\(mode == .week)|\(scenePhase == .active)") { if mode == .week { await week.load() } }
    }

    private var column: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if shape.hasSideBar, !shape.isSpread { picker.padding(.horizontal, RowFit.margin) }
                    switch mode {
                    case .week: WeekColumn(week: week) { day in withAnimation(.smooth(duration: 0.4)) { reader.scrollTo(day, anchor: .top) } }
                    case .seasons: SeasonChart(refreshes: refreshes) { if shape.isSpread { picker } }
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .refreshable {
            if mode == .week { return await week.load(fresh: true) }
            refreshes += 1
            try? await Task.sleep(for: .milliseconds(700)) // the spinner stays long enough to be seen
        }
    }

    private var picker: some View {
        Picker("Schedule", selection: $mode) {
            ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("schedule.mode")
    }
}

// MARK: - This week

/// What's airing, kept for as long as the page is.
@Observable
private final class AiringWeek {
    private(set) var listings: [AnimeSchedule.Listing] = []
    private(set) var phase: LoadPhase = .idle
    /// The day the listings were loaded on: another one loads them again.
    @ObservationIgnored private var loadedOn: Date?

    func load(fresh: Bool = false) async {
        let today = Calendar.current.startOfDay(for: .now)
        guard fresh || loadedOn != today || listings.isEmpty else { return }
        if listings.isEmpty { phase = .loading }
        do {
            listings = try await AnimeSchedule.airing(fresh: fresh)
            loadedOn = today
            phase = .loaded
        } catch is CancellationError {
        } catch {
            phase = .failed(ProviderError(error))
        }
    }
}

/// Until there's anything to list: that it's loading, or why there's nothing.
private struct WeekState: View {
    let week: AiringWeek

    var body: some View {
        switch week.phase {
        case .failed(let error):
            ListErrorView(error: error) { Task { await week.load() } }
                .frame(minHeight: 300)
        case .loaded:
            ContentUnavailableView("Nothing Airing", systemImage: "calendar",
                                   description: Text("AniList lists nothing airing right now."))
        case .idle, .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 240)
        }
    }
}

/// What's on next, and how long until it, by the minute.
private struct NextUp: View {
    let week: AiringWeek
    /// As tall as there's room for, when that's given.
    var height: CGFloat?

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let next = AnimeSchedule.next(week.listings, after: context.date) {
                NavigationLink(value: BrowseRoute.listing(next.entry)) { NextUpCard(listing: next, now: context.date, height: height) }
                    .buttonStyle(PressedStyle())
            }
        }
    }
}

/// The week ahead at a glance: what's on next, the days with how much airs on each (tap one to go
/// to it), then each day's shows in time order, their posters with when they air.
private struct WeekColumn: View {
    let week: AiringWeek
    let go: (Int) -> Void

    var body: some View {
        if week.listings.isEmpty {
            WeekState(week: week)
        } else {
            let days = AnimeSchedule.week(week.listings)
            VStack(alignment: .leading, spacing: 24) {
                VStack(spacing: 12) {
                    NextUp(week: week)
                    WeekStrip(week: days, go: go)
                }
                .padding(.horizontal, RowFit.margin)
                ForEach(Array(days.enumerated()), id: \.element.id) { offset, day in
                    if !day.listings.isEmpty { AiringDay(day: day, offset: offset).id(day.weekday) }
                }
            }
        }
    }
}

/// Unfolded: what's next and the week on one page, everything that airs in it, day by day, on the other.
private struct WeekSpread<Picker: View>: View {
    let week: AiringWeek
    @ViewBuilder let picker: Picker
    @State private var height: CGFloat = 611
    /// A day to go to, and the one the list's at.
    @State private var jump: Int?
    @State private var passed: Set<Int> = []

    var body: some View {
        let days = AnimeSchedule.week(week.listings), listed = days.filter { !$0.listings.isEmpty }
        Spread {
            VStack(spacing: 12) {
                picker
                if week.listings.isEmpty {
                    WeekState(week: week).frame(maxHeight: .infinity)
                } else {
                    NextUp(week: week, height: max(height - 132, 200)) // (all that the picker and the days leave)
                    WeekStrip(week: days, current: listed.last { passed.contains($0.weekday) }?.weekday ?? listed.first?.weekday) { jump = $0 }
                }
            }
            .padding(.leading, RowFit.margin)
            .padding(.top, 4)
        } trailing: {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                        ForEach(Array(days.enumerated()), id: \.element.id) { offset, day in
                            if !day.listings.isEmpty {
                                Section {
                                    ForEach(day.listings) { listing in
                                        NavigationLink(value: BrowseRoute.listing(listing.entry)) { AgendaRow(listing: listing, isToday: offset == 0) }
                                            .buttonStyle(PressedStyle())
                                    }
                                } header: {
                                    AgendaHeader(day: day, offset: offset)
                                        .id(day.weekday)
                                        .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView(axis: .vertical)).minY < 30 } action: { isPast in
                                            if isPast { passed.insert(day.weekday) } else { passed.remove(day.weekday) }
                                        }
                                }
                            }
                        }
                    }
                    .padding(.trailing, RowFit.margin - 6)
                    .padding(.bottom, 12)
                }
                .refreshable { await week.load(fresh: true) }
                .onChange(of: jump) { _, day in
                    guard let day else { return }
                    jump = nil
                    withAnimation(.smooth(duration: 0.4)) { reader.scrollTo(day, anchor: .top) }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height.settled } action: { height = $0 }
    }
}

/// A day down the list: its name, over its shows as they go by.
private struct AgendaHeader: View {
    let day: AnimeSchedule.Day
    let offset: Int

    var body: some View {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(day.name).font(.title2.bold())
            Text(date.formatted(.dateTime.month(.wide).day())).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(day.listings.count == 1 ? "1 show" : "\(day.listings.count) shows").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
        .padding(.trailing, 6)
        .background { Rectangle().fill(.background).padding(.top, -40).padding(.horizontal, -8) } // (and up behind the clock)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A show down the list: its poster, what airs, and when.
private struct AgendaRow: View {
    let listing: AnimeSchedule.Listing
    let isToday: Bool

    private var hasAired: Bool { isToday && AnimeSchedule.hasAired(listing) }

    var body: some View {
        HStack(spacing: 12) {
            PosterImage(anime: listing.anime, cornerRadius: 8)
                .frame(width: 50, height: 75)
            VStack(alignment: .leading, spacing: 3) {
                Text(SeriesFolding.seriesTitle(listing.title))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let episode = listing.nextEpisode {
                    Text(verbatim: hasAired ? "Episode \(max(episode - 1, 1)) is out" : "Episode \(episode)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let airing = listing.nextAiring {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(airing.formatted(date: .omitted, time: .shortened)).font(.subheadline.weight(.semibold).monospacedDigit())
                    if hasAired {
                        Image(systemName: "checkmark.circle.fill").font(.caption).accessibilityLabel("Aired")
                    } else if isToday {
                        Text(AnimeSchedule.countdown(to: airing, now: .now)).font(.caption.monospacedDigit()).foregroundStyle(.tint)
                    }
                }
                .foregroundStyle(hasAired ? .secondary : .primary)
                .lineLimit(1)
                .fixedSize()
            }
        }
        .padding(.vertical, 6)
        .padding(.trailing, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(.separator).frame(height: 0.5).padding(.leading, 62) }
        .contentShape(.rect)
        .hoverEffect()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("schedule.show")
    }
}

/// The next episode to air, across the page: its series' art, when, and how long until then.
private struct NextUpCard: View {
    let listing: AnimeSchedule.Listing
    let now: Date
    var height: CGFloat?
    @Environment(\.screenShape) private var shape

    /// Room for how long it is beside the words.
    private var isWide: Bool { shape.isWide && height == nil }

    var body: some View {
        let anime = listing.anime
        let store = SeriesPosterStore.shared
        let art = store.fanart(for: anime) ?? (store.isWaiting(for: anime) ? nil : store.poster(for: anime) ?? anime.poster)
        RemoteImage(url: art) { Rectangle().fill(.fill.tertiary) } failure: { MonogramArtwork(title: listing.title) }
            .frame(height: height ?? (isWide ? 230 : 176))
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.1), location: 0), .init(color: .black.opacity(0.35), location: 0.45), .init(color: .black.opacity(0.85), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Next Up", systemImage: "clock.fill").font(.subheadline.weight(.bold)).labelIconToTitleSpacing(5)
                        Text(SeriesFolding.seriesTitle(listing.title))
                            .font(isWide || height != nil ? .title.weight(.heavy) : .title2.weight(.heavy))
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
    /// The day a list beside it is at.
    var current: Int?
    let go: (Int) -> Void
    @Environment(\.screenShape) private var shape

    /// Room to say what the number is.
    private var isWide: Bool { shape.isWide && !shape.isSpread }

    var body: some View {
        HStack(spacing: isWide ? 10 : 6) {
            ForEach(Array(week.enumerated()), id: \.element.id) { offset, day in
                let isToday = current.map { $0 == day.weekday } ?? (offset == 0), count = day.listings.count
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
                    .frame(height: 72)
                    .background(isToday ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary), in: .rect(cornerRadius: 14, style: .continuous))
                    .opacity(count == 0 ? 0.45 : 1)
                }
                .buttonStyle(PressedStyle())
                .disabled(count == 0)
                .animation(.easeOut(duration: 0.2), value: isToday)
                .accessibilityLabel("\(day.name), \(count) shows")
                .accessibilityIdentifier("schedule.day")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge) // (seven across)
    }
}

/// A day's shows along a row.
private struct AiringDay: View {
    let day: AnimeSchedule.Day
    let offset: Int
    @State private var width: CGFloat = 382
    @Environment(\.screenShape) private var shape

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
                            AiringCard(listing: listing, isToday: offset == 0, width: RowFit.width(in: width, ideal: shape.isWide ? 126 : 104, least: 3))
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
        .onGeometryChange(for: CGFloat.self) { $0.size.width.settled } action: { width = $0 }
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
            CardWords(title: SeriesFolding.seriesTitle(listing.title), caption: caption, weight: .semibold,
                      tint: isToday && !hasAired ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary), keepsPlace: true)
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

nonisolated private enum SeasonKind: String, CaseIterable, Identifiable, Sendable {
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

/// A season's anime, most popular first: any season back to 1990, a page of 50 at a time.
private struct SeasonChart<ModePicker: View>: View {
    private typealias Kind = SeasonKind

    let refreshes: Int
    /// This week or the seasons: in the same row, where there's one for it.
    @ViewBuilder let modePicker: ModePicker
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
    @Environment(\.screenShape) private var shape
    @State private var geometry = FoldGeometry()
    @Environment(\.dynamicTypeSize) private var textSize

    /// This season, and the one after it (announced shows) at the latest.
    private let latest: (season: AnimeSchedule.Season, year: Int)

    init(refreshes: Int, @ViewBuilder modePicker: () -> ModePicker) {
        self.refreshes = refreshes
        self.modePicker = modePicker()
        let now = AnimeSchedule.Season.of(.now)
        _season = State(initialValue: now.season)
        _year = State(initialValue: now.year)
        latest = now.season.moved(by: 1, year: now.year)
    }

    private var atLatest: Bool { season == latest.season && year == latest.year }

    var body: some View {
        let shown = listings.filter { kind.includes($0.format) }
        let layout = FoldGridLayout.posters(for: geometry, text: textSize)
        VStack(alignment: .leading, spacing: 14) {
            bar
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
                LazyVGrid(columns: layout.columns, alignment: .leading, spacing: 16) {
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

    /// The season, the ones before and after it, and what to list of it, all in one row: unfolded
    /// with this week or the seasons too, half of it on each page.
    @ViewBuilder
    private var bar: some View {
        if shape.isSpread {
            Spread {
                HStack(spacing: 12) {
                    modePicker
                    seasonMenu
                }
                .padding(.leading, RowFit.margin)
            } trailing: {
                HStack(spacing: 12) {
                    steps
                    Spacer(minLength: 0)
                    kinds.frame(maxWidth: 220)
                }
                .padding(.trailing, RowFit.margin)
            }
            .frame(height: 38)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        } else {
            HStack(spacing: shape.isWide ? 16 : 8) {
                seasonMenu
                Spacer(minLength: 0)
                steps
                if shape.isWide {
                    kinds.frame(maxWidth: 220)
                } else {
                    Menu { kinds.pickerStyle(.inline) } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(kind == .all ? Color.primary : .white) // (named: a menu's label has colours of its own)
                            .frame(width: 40, height: 38)
                            .background(kind == .all ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.tint), in: .capsule)
                            .contentShape(.capsule)
                    }
                    .accessibilityLabel("Kind: \(kind.rawValue)")
                }
            }
            .padding(.horizontal, RowFit.margin)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
    }

    private var kinds: some View {
        Picker("Kind", selection: $kind) {
            ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    /// "❄ Winter 2027 ⌄": any season.
    private var seasonMenu: some View {
        Menu {
            Picker("Season", selection: $season) {
                ForEach(AnimeSchedule.Season.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) }
            }
            Picker("Year", selection: $year) {
                ForEach((1990...latest.year).reversed(), id: \.self) { Text(String($0)).tag($0) }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: season.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(season.color.gradient, in: .circle)
                Text("\(season.label) \(String(year))")
                    .font(.title3.weight(.heavy))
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
    }

    private var steps: some View {
        HStack(spacing: 0) {
            step("Previous season", "chevron.left", by: -1)
            Divider().frame(height: 18)
            step("Next season", "chevron.right", by: 1).disabled(atLatest)
        }
        .background(.fill.tertiary, in: .capsule)
    }

    private func step(_ name: String, _ symbol: String, by steps: Int) -> some View {
        Button { move(by: steps) } label: {
            Image(systemName: symbol).font(.subheadline.weight(.bold)).frame(width: shape.isWide ? 44 : 40, height: 38).contentShape(.rect)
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
#endif
