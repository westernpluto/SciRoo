import SwiftUI

// MARK: - About the show

/// "★ 85% · TV · Spring 2013 · Finished · WIT STUDIO": the stats as one quiet line, wrapping
/// between items (never inside one) when the screen is narrow.
struct ShowStatsLine: View {
    let info: ShowInfo

    private var parts: [String] {
        [info.formatLabel, info.seasonLabel, info.statusLabel, info.studios.first].compactMap { $0 }
    }

    private var spoken: String {
        var items = parts
        if let score = info.score { items.insert("Score \(score) percent", at: 0) }
        return items.joined(separator: ", ")
    }

    var body: some View {
        // non-breaking spaces inside each item, so "Spring 2013" stays together
        let rest = parts.map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: "\u{00A0}· ") // (a dot ends a line, never starts one)
        Group {
            if let score = info.score {
                let star = Text("\(Image(systemName: "star.fill"))\u{00A0}\(score)%")
                    .foregroundStyle(Color.star)
                    .fontWeight(.semibold)
                if rest.isEmpty {
                    star
                } else {
                    Text("\(star)\u{00A0}· \(rest)")
                }
            } else {
                Text(rest)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

extension Color {
    /// A score's star: gold that reads on white too, where yellow doesn't.
    #if os(macOS)
    static let star = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .systemYellow : NSColor(red: 0.9, green: 0.61, blue: 0, alpha: 1)
    })
    #else
    static let star = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemYellow : UIColor(red: 0.9, green: 0.61, blue: 0, alpha: 1)
    })
    #endif
}

/// The show's genres as small tags, scrolling sideways.
struct GenreTags: View {
    let genres: [String]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(genres, id: \.self) { genre in
                    Text(genre)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.fill.tertiary, in: .capsule)
                }
            }
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Genres: \(genres.formatted())")
    }
}

/// The synopsis: a few lines, the rest a tap away.
struct SynopsisText: View {
    let text: String
    /// Before it's opened up.
    var lines = 4
    /// Shown with the rest of it.
    var genres: [String] = []
    @State private var expanded = false
    /// The text's height in four lines, and in as many as it takes.
    @State private var shortHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    /// There's more than the four lines show, at this width and text size.
    private var isLong: Bool { fullHeight > shortHeight + 1 }

    private var words: some View {
        Text(text)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            words
                .foregroundStyle(.secondary)
                .lineLimit(expanded ? nil : lines)
                // (one length fades into the other: left to flow, words fly from line to line)
                .id(expanded)
                .transition(.opacity)
                .animation(.easeOut(duration: 0.2), value: expanded)
                .geometryGroup()
                .background(alignment: .top) {
                    ZStack(alignment: .top) {
                        words.lineLimit(lines).onGeometryChange(for: CGFloat.self) { $0.size.height.settled } action: { shortHeight = $0 }
                        words.onGeometryChange(for: CGFloat.self) { $0.size.height.settled } action: { fullHeight = $0 }
                    }
                    .hidden()
                    .accessibilityHidden(true)
                }
            if !genres.isEmpty, expanded || (fullHeight > 0 && !isLong) { GenreTags(genres: genres).padding(.vertical, 2).transition(.opacity) }
            if isLong {
                Button(expanded ? "Less" : "More") { expanded.toggle() }
                    .font(.callout.weight(.semibold))
                    .buttonStyle(PressedStyle())
                    .foregroundStyle(.tint)
                    .accessibilityIdentifier("detail.synopsis.more")
            }
        }
        .contentShape(.rect)
        .onTapGesture { if isLong { expanded.toggle() } }
    }
}

/// The franchise's seasons (or its movies and specials) as cards, oldest first, this one marked;
/// tapping another opens it in the page's place.
struct FranchiseRow: View {
    let title: String
    let entries: [ShowInfo.Entry]
    /// This show's MAL id: its card isn't a button.
    let currentMALID: Int?
    var numbered = false
    /// The entry being looked up (AniList id): its card shows a spinner, the others wait.
    var opening: Int?
    let onSelect: (ShowInfo.Entry) -> Void
    /// A card that's been in view a moment: made ready for a tap.
    var onPrefetch: ((ShowInfo.Entry) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        let isCurrent = entry.malID != nil && entry.malID == currentMALID
                        if isCurrent {
                            FranchiseCard(entry: entry, number: numbered ? index + 1 : nil, isCurrent: true)
                                .accessibilityIdentifier("franchise.current")
                        } else {
                            Button { onSelect(entry) } label: {
                                FranchiseCard(entry: entry, number: numbered ? index + 1 : nil, isCurrent: false,
                                              isOpening: opening == entry.id)
                            }
                            .buttonStyle(PressedStyle())
                            .disabled(opening != nil && opening != entry.id)
                            .accessibilityLabel(entry.title)
                            .accessibilityValue(title) // which row: "Movies", "Seasons"
                            .accessibilityIdentifier("franchise.card")
                            .task {
                                // in view for a moment (not scrolled past): ready it for a tap
                                try? await Task.sleep(for: .milliseconds(400))
                                if !Task.isCancelled { onPrefetch?(entry) }
                            }
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.never)
            .scrollClipDisabled()
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

struct FranchiseCard: View {
    let entry: ShowInfo.Entry
    let number: Int?
    let isCurrent: Bool
    var isOpening = false

    private var caption: String {
        var parts: [String] = []
        if !entry.isSeason, let format = entry.formatLabel { parts.append(format) }
        if let year = entry.year { parts.append(String(year)) }
        if let episodes = entry.episodes, entry.isSeason { parts.append(episodes == 1 ? "1 ep" : "\(episodes) eps") }
        if entry.status == "NOT_YET_RELEASED" { parts.append("Upcoming") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteImage(url: entry.cover) {
                Rectangle().fill(.fill.tertiary)
            } failure: {
                MonogramArtwork(title: entry.title)
            }
            .frame(width: 96, height: 136)
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .modifier(ArtEdge(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isCurrent ? Color.accentColor : .clear, lineWidth: 3)
            }
            .overlay {
                if isOpening {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.45))
                        ProgressView().tint(.white)
                    }
                    .transition(.opacity)
                }
            }
            .animation(.smooth, value: isOpening)
            .overlay(alignment: .topLeading) {
                if let number {
                    Text("\(number)")
                        .font(.caption.weight(.heavy).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(isCurrent ? Color.accentColor : .black.opacity(0.6), in: .circle)
                        .padding(6)
                }
            }
            Text(entry.title)
                .font(.caption.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
                .frame(width: 96, alignment: .leading)
            Text(isCurrent ? "Viewing" : caption)
                .font(.caption2)
                .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                .lineLimit(1)
                .frame(width: 96, alignment: .leading)
        }
        .contentShape(.rect)
        .hoverEffect()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.title)
        .accessibilityValue(isCurrent ? "This season" : caption)
        .accessibilityAddTraits(isCurrent ? [] : .isButton)
    }
}

/// Seasons, movies and specials of the show on screen, made ready before they're tapped: found
/// on the sources (once a run; a tap while it's under way waits for it), their info and episode
/// guide fetched, and for the likeliest taps (the seasons around this one) their episodes, so a
/// tap switches the page at once.
@MainActor
final class SeasonPrefetch {
    static let shared = SeasonPrefetch()
    private var tasks: [Int: Task<Anime?, Never>] = [:]
    private var episodesWarmed: Set<Int> = []

    /// The entry found on the sources (and made ready), from its earlier lookup if there was one.
    @discardableResult
    func prepare(_ entry: ShowInfo.Entry, franchise: ShowInfo?, history: HistoryStore, episodes: Bool) -> Task<Anime?, Never> {
        if let task = tasks[entry.anilistID] {
            if episodes, !episodesWarmed.contains(entry.anilistID) {
                episodesWarmed.insert(entry.anilistID)
                Task { if let show = await task.value { await Catalog.warmEpisodes(of: show) } }
            }
            return task
        }
        if episodes { episodesWarmed.insert(entry.anilistID) }
        let task = Task { () -> Anime? in
            async let warmed: Void = Catalog.warmSeason(malID: entry.malID, franchise: franchise)
            var show = await SeasonFinder.find(entry, in: history)
            // with its AniList cover (database art, as its card)
            if let cover = entry.cover { show?.poster = cover }
            if episodes, let show { await Catalog.warmEpisodes(of: show) }
            await warmed
            return show
        }
        tasks[entry.anilistID] = task
        return task
    }

    /// Forgets a lookup that found nothing, so a tap asks again.
    func forget(_ entry: ShowInfo.Entry) {
        tasks[entry.anilistID] = nil
        episodesWarmed.remove(entry.anilistID)
    }
}

/// Finds another season (or movie) of a show on the sources: in history first (so its
/// progress carries over), else by its titles, else (when AniList gives its MAL id) as its
/// episode guide lists it, playable by MAL id.
enum SeasonFinder {
    static func find(_ entry: ShowInfo.Entry, in history: HistoryStore) async -> Anime? {
        if let malID = entry.malID, let watched = history.entries.first(where: { $0.anime.malID == malID }) {
            return watched.anime
        }
        if let show = await Catalog.findShow(entry) { return show }
        guard let malID = entry.malID else { return nil }
        return Anime(id: "mal:\(malID)", title: entry.title, malID: malID, poster: entry.cover, altTitles: entry.altTitles)
    }
}

// MARK: - An episode

/// An episode at a long press: its still, title, air date and running time, and its
/// description. (A tap plays it.)
struct EpisodePreview: View {
    let episode: Episode
    /// Wide art for an episode without a still (the show's background).
    var fallbackArt: URL?
    var progress: EpisodeProgress?

    private var meta: String {
        var parts: [String] = []
        if let rating = episode.rating { parts.append("★ " + String(format: "%.1f", rating)) }
        if let date = episode.airDate.flatMap({ try? Date($0, strategy: .iso8601.year().month().day()) }) {
            parts.append(date.formatted(.dateTime.month(.abbreviated).day().year()))
        }
        if let runtime = episode.runtime { parts.append("\(runtime) min") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RemoteImage(url: episode.thumbnail ?? fallbackArt) {
                Rectangle().fill(.fill.tertiary)
            } failure: {
                Rectangle().fill(.fill.tertiary)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .bottom) {
                if let progress, progress.fraction > 0.02, !progress.isFinished {
                    ProgressLine(fraction: progress.fraction).padding(12)
                }
            }
            .clipShape(.rect(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text("EPISODE \(episode.number)")
                    .font(.caption2.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(.secondary)
                Text(episode.title ?? "Episode \(episode.number)")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if !meta.isEmpty {
                    Text(meta)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let overview = episode.overview {
                    Text(overview)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(7)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 3)
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(12)
        .frame(width: 340)
        .accessibilityIdentifier("episode.preview")
    }
}
