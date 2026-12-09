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

/// The franchise's seasons (or its movies and specials) as cards, oldest first, this one marked.
struct FranchiseRow: View {
    let title: String
    let entries: [ShowInfo.Entry]
    /// This show's MAL id: its card isn't a link.
    let currentMALID: Int?
    var numbered = false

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
                        } else {
                            NavigationLink(value: BrowseRoute.season(entry)) {
                                FranchiseCard(entry: entry, number: numbered ? index + 1 : nil, isCurrent: false)
                            }
                            .buttonStyle(.plain)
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
            Text(isCurrent ? "Watching" : caption)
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

/// Another season, opened from the seasons row: found on the sources (or in history, so its
/// progress carries over), then shown like any show.
struct SeasonDestination: View {
    let entry: ShowInfo.Entry
    @Environment(HistoryStore.self) private var history
    @State private var found: Anime?
    @State private var searched = false

    var body: some View {
        Group {
            if let found {
                AnimeDetailView(anime: found)
                    .id(found.id)
            } else if searched {
                ContentUnavailableView("Not Found", systemImage: "magnifyingglass",
                                       description: Text("No source lists \(entry.title) yet."))
                    .navigationTitle(entry.title)
            } else {
                ProgressView("Finding \(entry.title)…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle(entry.title)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task {
            guard found == nil else { return }
            if let malID = entry.malID, let watched = history.entries.first(where: { $0.anime.malID == malID }) {
                found = watched.anime
                return
            }
            if let show = await Catalog.findShow(entry) {
                found = show
            } else if let malID = entry.malID {
                // on no source by name: its episode guide still lists it, and it plays by MAL id
                found = Anime(id: "mal:\(malID)", title: entry.title, malID: malID, poster: entry.cover,
                              altTitles: entry.altTitles)
            }
            searched = true
        }
    }
}

// MARK: - An episode

/// What tapping an episode shows: its still with a play button, its title and a short
/// description, then Play (or Resume) and Download.
struct EpisodeSheet: View {
    let episode: Episode
    let show: Anime
    /// Art for an episode the guide has no still for.
    var fallbackArt: URL?
    let mode: AudioMode
    let progress: EpisodeProgress?
    let download: DownloadItem?
    let onPlay: () -> Void
    let onDownload: () -> Void

    private var resumable: Bool { progress?.isResumable == true }

    private var meta: String {
        var parts: [String] = []
        if let date = episode.airDate.flatMap({ try? Date($0, strategy: .iso8601.year().month().day()) }) {
            parts.append(date.formatted(.dateTime.month(.abbreviated).day().year()))
        }
        if let runtime = episode.runtime { parts.append("\(runtime) min") }
        parts.append(mode.label)
        return parts.joined(separator: " · ")
    }

    var body: some View {
        GeometryReader { proxy in
            // wider than tall with room for two columns (unfolded, landscape): the still beside
            // the words, so Play is in view without scrolling
            let sideBySide = proxy.size.width >= 640 && proxy.size.width > proxy.size.height * 1.15
            ScrollView {
                Group {
                    if sideBySide {
                        HStack(alignment: .top, spacing: 24) {
                            still
                                .frame(width: min((proxy.size.width - 64) * 0.52, 560))
                            details
                        }
                        .frame(maxWidth: 1040, alignment: .leading)
                    } else {
                        VStack(alignment: .leading, spacing: 18) {
                            still
                            details
                        }
                        .frame(maxWidth: 640, alignment: .leading)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("episode.sheet")
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("EPISODE \(episode.number)")
                    .font(.caption.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(.secondary)
                Text(episode.title ?? "Episode \(episode.number)")
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if let rating = episode.rating {
                        Label(String(format: "%.1f", rating), systemImage: "star.fill")
                            .foregroundStyle(.yellow)
                            .fontWeight(.semibold)
                        Text("·")
                    }
                    Text(meta)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            Text(episode.overview ?? "No description for this episode yet.")
                .font(.body)
                .foregroundStyle(episode.overview == nil ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
            actions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var still: some View {
        Button(action: onPlay) {
            RemoteImage(url: episode.thumbnail ?? fallbackArt ?? show.poster) {
                Rectangle().fill(.fill.tertiary)
            } failure: {
                MonogramArtwork(title: show.title)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
            }
            .overlay {
                Image(systemName: "play.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: 2) // the triangle's weight sits left of its frame
                    .frame(width: 72, height: 72)
                    .background(.black.opacity(0.32), in: .circle)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 4)
            }
            .overlay(alignment: .bottom) {
                if let progress, progress.fraction > 0.02 {
                    GeometryReader { proxy in
                        Capsule().fill(.white.opacity(0.35))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.tint).frame(width: max(proxy.size.width * progress.fraction, 6))
                            }
                    }
                    .frame(height: 4)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }
            .clipShape(.rect(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(resumable ? "Resume episode \(episode.number)" : "Play episode \(episode.number)")
        .accessibilityIdentifier("episode.sheet.play")
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                Label(resumable ? "Resume" : "Play", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)

            Button(action: onDownload) {
                switch download?.state {
                case .finished?:
                    Label("Downloaded", systemImage: "checkmark.circle")
                case .downloading?, .queued?:
                    Label("\(Int((download?.progress ?? 0) * 100))%", systemImage: "arrow.down.circle")
                default:
                    Label("Download", systemImage: "arrow.down.circle")
                }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .disabled(download != nil && download?.state != .failed)
        }
    }
}
