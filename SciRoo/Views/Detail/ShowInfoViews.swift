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
        let rest = parts.map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: " · ")
        Group {
            if let score = info.score {
                let star = Text("\(Image(systemName: "star.fill"))\u{00A0}\(score)%")
                    .foregroundStyle(.yellow)
                    .fontWeight(.semibold)
                if rest.isEmpty {
                    star
                } else {
                    Text("\(star) · \(rest)")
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
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Genres: \(genres.formatted())")
    }
}

/// The synopsis: four lines, the rest a tap away.
struct SynopsisText: View {
    let text: String
    @State private var expanded = false

    private var isLong: Bool { text.count > 220 || text.contains("\n") }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(expanded ? nil : 4)
                .fixedSize(horizontal: false, vertical: true)
                .animation(.smooth, value: expanded)
            if isLong {
                Button(expanded ? "Less" : "More") { expanded.toggle() }
                    .font(.callout.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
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
                            .buttonStyle(.plain)
                            .disabled(opening != nil && opening != entry.id)
                            .accessibilityLabel(entry.title)
                            .accessibilityIdentifier("franchise.card")
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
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
                    GeometryReader { proxy in
                        Capsule().fill(.white.opacity(0.35))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.tint).frame(width: max(proxy.size.width * progress.fraction, 6))
                            }
                    }
                    .frame(height: 4)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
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
