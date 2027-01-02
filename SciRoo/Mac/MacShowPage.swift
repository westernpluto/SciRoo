#if os(macOS)
import SwiftUI

/// A show's page on a Mac: its art across the top with its logo, what it is and Play on it; its
/// episodes under that; then the rest of its series, and the facts. (`ShowPage` finds all this out:
/// here it's only shown.)
struct MacShowPage: View {
    let show: Anime
    let title: String
    let info: ShowInfo?
    /// Its facts are still on their way.
    let awaitsInfo: Bool
    let art: EpisodeGuide.Art?
    let cover: URL?
    let banner: URL?
    let episodes: [Episode]
    let isLoading: Bool
    /// Another season's on its way: these are the last one's.
    let isSwitching: Bool
    let isFeature: Bool
    let isUnreleased: Bool
    let lastWatched: String?
    let primaryTitle: String
    let primaryIndex: Int?
    let source: Source
    @Binding var mode: AudioMode
    @Binding var newestFirst: Bool
    let franchise: ShowInfo?
    let seasons: [ShowInfo.Entry]
    let currentMALID: Int?
    /// The season that's being opened.
    let opening: Int?
    let play: (Episode) -> Void
    let playPrimary: () -> Void
    let pick: (Source) -> Void
    let openSeason: (ShowInfo.Entry) -> Void
    let prefetch: (ShowInfo.Entry) -> Void

    @Environment(HistoryStore.self) private var history
    @Environment(DownloadStore.self) private var downloads
    @State private var viewport = CGSize(width: 1020, height: 800)
    @State private var bar: CGFloat = 52
    @State private var isPastHero = false
    /// The name on the art has scrolled away: the window's bar has it.
    @State private var hasPassedTitle = false
    /// Which of a long show's episodes are listed (the first of them).
    @State private var chunk: Int?
    @State private var showsSynopsis = false

    private var heroHeight: CGFloat { min(max(viewport.height * 0.66, 450), 680) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                hero
                if !isFeature, !isUnreleased { episodeSection }
                if seasons.count > 1 { row("Seasons", seasons, isNumbered: true) }
                if let franchise {
                    if franchise.movies.contains(where: { $0.malID != currentMALID }) { row("Movies", franchise.movies) }
                    if seasons.count == 1, isFeature { row("Series", seasons) }
                    if franchise.specials.contains(where: { $0.malID != currentMALID }) { row("Specials", franchise.specials) }
                }
                if let info { Facts(info: info, show: show).padding(.horizontal, MacMetrics.margin) }
            }
            .padding(.bottom, 40)
        }
        .scrollEdgeEffectHidden(!isPastHero, for: .top)
        .onScrollGeometryChange(for: Bool.self) { [height = heroHeight] in $0.contentOffset.y + $0.contentInsets.top > height * 0.3 } action: { isPastHero = $1 }
        .onScrollGeometryChange(for: Bool.self) { [height = heroHeight] in $0.contentOffset.y + $0.contentInsets.top > height - 190 } action: { hasPassedTitle = $1 }
        .onGeometryChange(for: CGSize.self) { $0.settledSize } action: { viewport = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top.settled } action: { bar = $0 }
        .toolbar(removing: hasPassedTitle ? nil : .title)
        .toolbarBackgroundVisibility(isPastHero ? .automatic : .hidden, for: .windowToolbar)
    }

    // MARK: The top

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            Color.clear.overlay(alignment: .top) {
                if let wide = art?.fanart ?? banner {
                    RemoteImage(url: wide) { Color.clear } failure: { Color.clear }.transition(.opacity)
                } else {
                    SoftImage(url: cover).opacity(0.8)
                }
            }
            .animation(.easeOut(duration: 0.4), value: art?.fanart)
            .clipped()
            ArtScrim()
            VStack(alignment: .leading, spacing: 14) {
                ShowLogo(url: art?.logo, title: SeriesFolding.seriesTitle(title))
                // (the logo's the series': which season this is)
                if title != SeriesFolding.seriesTitle(title) || seasons.count > 1 {
                    Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                }
                facts
                synopsis
                actions.padding(.top, 4)
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(.horizontal, MacMetrics.margin)
            .padding(.bottom, 30)
        }
        .frame(height: heroHeight)
        .frame(maxWidth: .infinity)
        .clipped()
        .backgroundExtensionEffect()
        .padding(.top, -bar)
    }

    /// "★ 90%  ·  TV  ·  Fall 2023  ·  28 episodes  ·  MADHOUSE".
    private var facts: some View {
        HStack(spacing: 8) {
            if let info {
                if let score = info.score {
                    Label("\(score)%", systemImage: "star.fill").labelStyle(.titleAndIcon).labelIconToTitleSpacing(4).foregroundStyle(.yellow)
                }
                let count = isFeature ? info.runtimeLabel : episodes.isEmpty ? info.episodes.map { "\($0) episodes" } : episodes.count == 1 ? "1 episode" : "\(episodes.count) episodes"
                Text([info.formatLabel, info.seasonLabel, count, info.status == "RELEASING" ? "Airing" : nil, info.genres.prefix(3).joined(separator: ", ")]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  "))
            } else if awaitsInfo {
                Text("TV  ·  Spring 2024  ·  12 episodes  ·  Adventure, Drama").redacted(reason: .placeholder).opacity(0.5)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white.opacity(0.88))
        .lineLimit(1)
    }

    @ViewBuilder
    private var synopsis: some View {
        if let text = info?.synopsis {
            Button { showsSynopsis = true } label: {
                Text(text)
                    .font(.system(size: 13.5))
                    .lineSpacing(2)
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: 560, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Read all of it")
            .popover(isPresented: $showsSynopsis, arrowEdge: .trailing) {
                ScrollView {
                    Text(text).font(.system(size: 13)).lineSpacing(3).textSelection(.enabled).padding(20).frame(width: 380, alignment: .leading)
                }
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
            }
        } else if awaitsInfo {
            Text(String(repeating: "What it is about, in a few words. ", count: 7))
                .font(.system(size: 13.5)).lineSpacing(2).lineLimit(3).foregroundStyle(.white)
                .frame(maxWidth: 560, alignment: .leading).redacted(reason: .placeholder).opacity(0.35)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if isUnreleased, let info {
                Label(info.premiereLabel, systemImage: "calendar")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 34).background(.white.opacity(0.2), in: .capsule)
            } else {
                Button(action: playPrimary) {
                    HStack(spacing: 7) {
                        if primaryIndex == nil { ProgressView().controlSize(.mini).environment(\.colorScheme, .light) } else { Image(systemName: "play.fill") }
                        Text(primaryTitle)
                    }
                    .frame(minWidth: 110)
                }
                .buttonStyle(ArtButtonStyle(isMain: true))
                .disabled(primaryIndex == nil)
                Menu {
                    Picker("Audio", selection: $mode) { ForEach(AudioMode.allCases) { Text($0 == .sub ? "Japanese, with Subtitles" : "English Dub").tag($0) } }.pickerStyle(.inline)
                    Picker("Source", selection: Binding(get: { source }, set: { pick($0) })) { ForEach(Source.allCases) { Text($0.name).tag($0) } }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Text("\(mode.label) · \(source.name)")
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
                    }
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(ArtButtonStyle())
                .fixedSize()
                .help("Audio and Source")
                if let index = primaryIndex { downloadMenu(from: index) }
            }
        }
    }

    private func downloadMenu(from index: Int) -> some View {
        Menu {
            if isFeature {
                Button("Download") { download(episodes[index...index]) }
            } else {
                Button("Episode \(episodes[index].number)") { download(episodes[index...index]) }
                if episodes.count - index > 1 {
                    Button("Next \(min(episodes.count - index, 5)) Episodes") { download(episodes[index...].prefix(5)) }
                }
                if episodes.count > 5, episodes.count <= 60 { Button("All \(episodes.count) Episodes") { download(episodes[...]) } }
            }
        } label: {
            Image(systemName: "arrow.down.to.line").accessibilityLabel("Download")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(ArtButtonStyle())
        .fixedSize()
        .help("Download")
    }

    private func download(_ picked: ArraySlice<Episode>) {
        for episode in picked { downloads.download(episode, of: show, mode: mode) }
    }

    // MARK: Episodes

    /// A long show's in hundreds: nobody scrolls through a thousand.
    private static let most = 100
    private var ordered: [Episode] { newestFirst ? episodes.reversed() : episodes }
    private var first: Int {
        if let chunk { return min(chunk, max(episodes.count - 1, 0) / Self.most * Self.most) }
        // where you are
        guard let primaryIndex else { return 0 }
        return (newestFirst ? episodes.count - 1 - primaryIndex : primaryIndex) / Self.most * Self.most
    }

    private var episodeSection: some View {
        let isLong = episodes.count > Self.most, shown = isLong ? Array(ordered.dropFirst(first).prefix(Self.most)) : ordered
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text("Episodes").font(.system(size: 19, weight: .bold)).accessibilityAddTraits(.isHeader)
                if seasons.count > 1, let here = seasons.firstIndex(where: { $0.malID == currentMALID }) {
                    Menu {
                        ForEach(Array(seasons.enumerated()), id: \.element.id) { index, season in
                            Toggle(isOn: Binding(get: { index == here }, set: { if $0 { openSeason(season) } })) {
                                Text("Season \(index + 1)")
                                if let year = season.year { Text(String(year)) }
                            }
                        }
                    } label: {
                        Text("Season \(here + 1)")
                    }
                    .fixedSize()
                    .disabled(opening != nil)
                    if opening != nil { ProgressView().controlSize(.small) }
                }
                if isLong {
                    Menu {
                        Picker("Episodes", selection: Binding(get: { first }, set: { chunk = $0 })) {
                            ForEach(Array(stride(from: 0, to: episodes.count, by: Self.most)), id: \.self) { Text(range(from: $0)).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: {
                        Text(range(from: first))
                    }
                    .fixedSize()
                }
                Spacer(minLength: 0)
                if episodes.count > 1 {
                    Button { newestFirst.toggle(); chunk = isLong ? 0 : nil } label: {
                        Label(newestFirst ? "Newest First" : "Oldest First", systemImage: "arrow.up.arrow.down")
                    }
                    .help("Turn the Order Around")
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 232, maximum: 340), spacing: MacMetrics.gap, alignment: .top)], alignment: .leading, spacing: 28) {
                if episodes.isEmpty, isLoading {
                    ForEach(0..<8, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 9) {
                            RoundedRectangle(cornerRadius: MacMetrics.corner, style: .continuous).fill(.fill.tertiary).aspectRatio(16 / 9, contentMode: .fit)
                            Capsule().fill(.fill.tertiary).frame(width: 130, height: 10)
                            Capsule().fill(.fill.quaternary).frame(width: 64, height: 8)
                        }
                        .accessibilityHidden(true)
                    }
                }
                ForEach(shown, id: \.listID) { episode in
                    MacEpisodeCard(episode: episode, show: show, mode: mode, fallback: art?.fanart ?? banner,
                                   isLast: episode.number == lastWatched) { play(episode) }
                }
            }
            .opacity(isSwitching ? 0.35 : 1)
            .allowsHitTesting(!isSwitching)
            .animation(.smooth(duration: 0.25), value: isSwitching)
        }
        .padding(.horizontal, MacMetrics.margin)
    }

    private func range(from first: Int) -> String {
        let list = ordered, last = min(first + Self.most, list.count) - 1
        guard list.indices.contains(first), last >= first else { return "" }
        return "\(list[first].number) – \(list[last].number)"
    }

    // MARK: The rest of the series

    private func row(_ title: String, _ entries: [ShowInfo.Entry], isNumbered: Bool = false) -> some View {
        MacSection(title: title) {
            MacRow {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    SeasonCard(entry: entry, number: isNumbered ? index + 1 : nil, isCurrent: entry.malID != nil && entry.malID == currentMALID,
                               isOpening: opening == entry.id) { openSeason(entry) }
                        .task {
                            try? await Task.sleep(for: .milliseconds(400))
                            if !Task.isCancelled, entry.malID != currentMALID { prefetch(entry) }
                        }
                }
            }
        }
    }
}

/// An episode: its still, Play under the pointer, and what it's about.
private struct MacEpisodeCard: View {
    let episode: Episode
    let show: Anime
    let mode: AudioMode
    let fallback: URL?
    /// The one watched last.
    let isLast: Bool
    let play: () -> Void
    @State private var isUnder = false
    @Environment(HistoryStore.self) private var history
    @Environment(DownloadStore.self) private var downloads

    private var aired: String? {
        episode.airDate.flatMap { try? Date($0, strategy: .iso8601.year().month().day()) }?.formatted(.dateTime.month(.abbreviated).day().year())
    }

    var body: some View {
        let progress = history.progress(for: show, episode: episode), isSeen = progress?.isFinished == true
        let left = progress.flatMap { $0.fraction > 0.02 && !$0.isFinished ? max(Int((($0.duration - $0.position) / 60).rounded()), 1) : nil }
        let download = downloads.item(show, episode, mode)
        Button(action: play) {
            VStack(alignment: .leading, spacing: 9) {
                RemoteImage(url: episode.thumbnail ?? fallback) { Rectangle().fill(.fill.tertiary) } failure: { Rectangle().fill(.fill.tertiary) }
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        if episode.thumbnail == nil {
                            Color.black.opacity(0.35).overlay { if !isUnder { Text(episode.number).font(.system(size: 26, weight: .bold).monospacedDigit()).foregroundStyle(.white) } }
                        }
                    }
                    .overlay { Color.black.opacity(isUnder ? 0.3 : isSeen ? 0.25 : 0) }
                    .overlay {
                        if isUnder {
                            Image(systemName: "play.fill").font(.system(size: 17, weight: .bold)).offset(x: 1)
                                .foregroundStyle(.white)
                                .frame(width: 46, height: 46)
                                .glassEffect(.regular, in: .circle)
                                .environment(\.colorScheme, .dark)
                                .transition(.opacity.combined(with: .scale(scale: 0.8)))
                        }
                    }
                    .overlay(alignment: .bottom) { if let progress, left != nil { ProgressFoot(fraction: progress.fraction) } }
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 4) {
                            EpisodeDownloadBadge(download: download, onArt: true)
                            if isSeen { Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).symbolRenderingMode(.palette).foregroundStyle(.white, .tint) }
                        }
                        .padding(8)
                    }
                    .clipShape(.rect(cornerRadius: MacMetrics.corner, style: .continuous))
                    .modifier(ArtEdge(cornerRadius: MacMetrics.corner))
                    .overlay {
                        if isLast { RoundedRectangle(cornerRadius: MacMetrics.corner + 3, style: .continuous).strokeBorder(.tint, lineWidth: 2).padding(-4) }
                    }
                    .scaleEffect(isUnder ? 1.02 : 1)
                    .shadow(color: .black.opacity(isUnder ? 0.28 : 0.08), radius: isUnder ? 12 : 3, y: isUnder ? 7 : 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title.map { "\(episode.number). \($0)" } ?? "Episode \(episode.number)")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text([left.map { "\($0) min left" } ?? episode.runtime.map { "\($0) min" }, aired].compactMap { $0 }.joined(separator: "  ·  "))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(left == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                    if let overview = episode.overview {
                        Text(overview).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).lineSpacing(1).multilineTextAlignment(.leading)
                    }
                }
                .opacity(isSeen ? 0.75 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.26, bounce: 0.15), value: isUnder)
        .onPointer { isUnder = $0 }
        .help(episode.overview ?? "")
        .contextMenu {
            Button("Play", systemImage: "play", action: play)
            Divider()
            switch download?.state {
            case nil: Button("Download", systemImage: "arrow.down.circle") { downloads.download(episode, of: show, mode: mode) }
            case .failed?: Button("Download Again", systemImage: "arrow.clockwise") { downloads.download(episode, of: show, mode: mode) }
            case .queued?, .downloading?: Button("Pause Download", systemImage: "pause") { if let download { downloads.pause(download.id) } }
            case .paused?: Button("Resume Download", systemImage: "arrow.down.circle") { if let download { downloads.resume(download.id) } }
            case .finished?: EmptyView()
            }
            if let download { Button("Remove Download", systemImage: "trash", role: .destructive) { downloads.remove(download.id) } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Episode \(episode.number)" + (episode.title.map { ", \($0)" } ?? ""))
        .accessibilityValue(isSeen ? "Watched" : left.map { "\($0) minutes left" } ?? "")
        .accessibilityAddTraits(.isButton)
    }
}

/// Another season, movie or special of the series.
private struct SeasonCard: View {
    let entry: ShowInfo.Entry
    let number: Int?
    let isCurrent: Bool
    let isOpening: Bool
    let open: () -> Void
    @State private var isUnder = false

    private var caption: String {
        [number == nil ? entry.formatLabel.flatMap { entry.isSeason ? nil : $0 } : entry.title, entry.year.map(String.init),
         entry.status == "NOT_YET_RELEASED" ? "Upcoming" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        Button { if !isCurrent { open() } } label: {
            VStack(alignment: .leading, spacing: 9) {
                RemoteImage(url: entry.cover) { Rectangle().fill(.fill.tertiary) } failure: { MonogramArtwork(title: entry.title) }
                    .frame(width: 132, height: 198)
                    .clipShape(.rect(cornerRadius: MacMetrics.corner, style: .continuous))
                    .modifier(ArtEdge(cornerRadius: MacMetrics.corner))
                    .overlay { if isOpening { Color.black.opacity(0.4).clipShape(.rect(cornerRadius: MacMetrics.corner)).overlay { ProgressView().environment(\.colorScheme, .dark) } } }
                    .overlay { if isCurrent { RoundedRectangle(cornerRadius: MacMetrics.corner + 3, style: .continuous).strokeBorder(.tint, lineWidth: 2).padding(-4) } }
                    .scaleEffect(isUnder && !isCurrent ? 1.03 : 1)
                    .shadow(color: .black.opacity(isUnder && !isCurrent ? 0.3 : 0.1), radius: isUnder && !isCurrent ? 12 : 3, y: isUnder && !isCurrent ? 7 : 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(number.map { "Season \($0)" } ?? entry.title).font(.system(size: 13, weight: .medium)).lineLimit(number == nil ? 2 : 1).multilineTextAlignment(.leading)
                    Text(caption).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: 132, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.26, bounce: 0.15), value: isUnder)
        .onPointer { isUnder = $0 }
        .help(entry.title)
        .accessibilityLabel(entry.title)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// What's known about it, in columns along the foot of the page.
private struct Facts: View {
    let info: ShowInfo
    let show: Anime

    private var lines: [(String, String)] {
        let names = ([show.title] + show.altTitles).filter { $0 != info.title }
        return [
            ("Studio", info.studios.joined(separator: ", ")),
            ("Aired", info.seasonLabel ?? ""),
            ("Status", info.statusLabel ?? ""),
            ("Format", [info.formatLabel, info.runtimeLabel.map { info.format == "MOVIE" ? $0 : "\($0) each" }].compactMap { $0 }.joined(separator: ", ")),
            ("Genres", info.genres.joined(separator: ", ")),
            ("Also Known As", names.prefix(2).joined(separator: "\n")),
        ].filter { !$0.1.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Divider()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 280), spacing: 24, alignment: .topLeading)], alignment: .leading, spacing: 18) {
                ForEach(lines, id: \.0) { name, value in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        Text(value).font(.system(size: 12.5)).textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
#endif
