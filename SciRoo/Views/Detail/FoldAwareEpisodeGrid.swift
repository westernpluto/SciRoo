import SwiftUI

/// Where the hinge is, read from the iPhone Duo reserved-region API.
/// Coordinates are in the scroll view's *content* space (leading safe-area inset removed),
/// so they line up with the grid's own padding.
nonisolated struct FoldGeometry: Equatable, Sendable {
    var contentWidth: CGFloat = 0
    /// Of what shows of the view at once.
    var height: CGFloat = 0
    /// The device has a division region (active or not): prefer an even column count so the
    /// grid splits cleanly whenever the display folds.
    var deviceHasFold = false
    /// An active fold running top-to-bottom (book pose) that crosses this view.
    var foldMinX: CGFloat?
    var foldMaxX: CGFloat?

    static func read(_ proxy: GeometryProxy) -> FoldGeometry {
        let leading = proxy.settledSafeArea.leading
        let width = max(proxy.settledSize.width - leading - proxy.settledSafeArea.trailing, 0).settled
        let divisions = proxy.reservedRegions(kind: .division, options: .includeInactive)
        var geometry = FoldGeometry(contentWidth: width, height: proxy.settledSize.height, deviceHasFold: !divisions.isEmpty)
        // A horizontal fold (laptop pose) is left alone: continuous scrolling content
        // shouldn't displace, per the iPhone Duo HIG.
        if let fold = divisions.first(where: { $0.isActive && $0.frame.height > $0.frame.width }) {
            let minX = (fold.frame.minX - leading).settled
            let maxX = (fold.frame.maxX - leading).settled
            if minX > 0, maxX < width {
                geometry.foldMinX = minX
                geometry.foldMaxX = maxX
            }
        }
        return geometry
    }
}

/// Grid columns that never put a cell across the fold of iPhone Duo. Scrolling containers don't
/// split around a division by themselves, so in book pose the grid becomes two halves, each
/// filled from its own edge, with the hinge in the gutter; otherwise the column count stays even on a device with a fold.
struct FoldGridLayout {
    var columns: [GridItem]
    var leadingInset: CGFloat
    var trailingInset: CGFloat
    /// Width of the leading half in book pose, for headers that should stay on one side.
    var headerWidth: CGFloat?

    static func make(for geometry: FoldGeometry, minCellWidth: CGFloat, spacing: CGFloat,
                     margin: CGFloat = 16, foldGap: CGFloat = 2, maxColumns: Int = 12) -> FoldGridLayout {
        let width = geometry.contentWidth > 0 ? geometry.contentWidth : 390

        if let minX = geometry.foldMinX, let maxX = geometry.foldMaxX {
            let leftWidth = minX - margin - foldGap
            let rightWidth = width - maxX - margin - foldGap
            if min(leftWidth, rightWidth) >= minCellWidth {
                // Each half filled from its own leading edge, with as many cells as it has room
                // for (a bar down one side leaves that half narrower), all the same size, and
                // the hinge between them.
                func cell(_ side: CGFloat, _ count: Int) -> CGFloat { (side - spacing * CGFloat(count - 1)) / CGFloat(count) }
                func most(_ side: CGFloat) -> Int { max(1, Int((side + spacing) / (minCellWidth + spacing))) }
                // (of the ways to divide them, the one that leaves the least empty)
                let ways = (1...most(leftWidth)).flatMap { left in (1...most(rightWidth)).map { right in (left: left, right: right) } }
                    .filter { $0.left + $0.right <= max(maxColumns, 2) }
                func empty(_ way: (left: Int, right: Int)) -> CGFloat {
                    let size = min(cell(leftWidth, way.left), cell(rightWidth, way.right))
                    return CGFloat(way.left) * (cell(leftWidth, way.left) - size) + CGFloat(way.right) * (cell(rightWidth, way.right) - size)
                        // big cells aren't better: near the size asked for
                        + max(size - minCellWidth * 1.35, 0) * 2
                }
                let (left, right) = ways.min { empty($0) < empty($1) } ?? (1, 1)
                let size = min(cell(leftWidth, left), cell(rightWidth, right)).rounded(.down)
                func used(_ count: Int) -> CGFloat { size * CGFloat(count) + spacing * CGFloat(count - 1) }
                let gutter = (leftWidth - used(left)) + (maxX - minX) + 2 * foldGap
                let columns = (0..<(left + right)).map { index in
                    GridItem(.fixed(size), spacing: index == left - 1 ? gutter : spacing, alignment: .top)
                }
                return FoldGridLayout(columns: columns, leadingInset: margin,
                                      trailingInset: margin + (rightWidth - used(right)), headerWidth: leftWidth)
            }
        }

        var count = max(2, Int((width - 2 * margin + spacing) / (minCellWidth + spacing)))
        if geometry.deviceHasFold && !count.isMultiple(of: 2) { count -= 1 }
        count = min(max(count, 2), maxColumns)
        return FoldGridLayout(columns: Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: count),
                              leadingInset: margin, trailingInset: margin, headerWidth: nil)
    }
}

/// Episode grid that never puts a cell across the fold of iPhone Duo.
/// Scrolling containers don't split around a division by themselves, so when the device is
/// partially open like a book the grid becomes two mirrored halves with the hinge in the gutter,
/// and the header stays in the leading half.
struct FoldAwareEpisodeGrid<Header: View>: View {
    let anime: Anime
    let episodes: [Episode]
    /// Cards in grey while the episodes are on their way.
    let placeholders: Int
    let lastWatched: String?
    /// A tap: play the episode.
    let onPlay: (Episode) -> Void
    /// The audio mode episodes play (and download) in.
    var mode: AudioMode = .sub
    /// Art shown blurred behind the top of the page.
    var backdrop: URL?
    /// A wide picture of the show (its TVDB background) shown sharp across the top of the page,
    /// in place of the blurred backdrop, the header rising into its lower edge.
    var hero: URL?
    /// Wide art for an episode without a still (never a poster: it'd be cropped to a strip).
    var wideArt: URL?
    /// The episodes are the last season's, the next ones on their way: dimmed, not tappable.
    var dimmed = false
    /// Told when the show's title scrolls up under the navigation bar, and back.
    var onTitlePassed: (Bool) -> Void = { _ in }
    let header: Header

    @Environment(HistoryStore.self) private var history
    @Environment(DownloadStore.self) private var downloads
    @Environment(\.isWideLayout) private var isWide
    @State private var geometry = FoldGeometry()

    private let margin: CGFloat = 20
    private let spacing: CGFloat = 10
    private let minCellWidth: CGFloat = 68
    private let foldGap: CGFloat = 2 // (the hinge's own region has room around it)

    init(anime: Anime, episodes: [Episode], placeholders: Int = 0, lastWatched: String?, mode: AudioMode = .sub, backdrop: URL? = nil,
         hero: URL? = nil, wideArt: URL? = nil, dimmed: Bool = false, onTitlePassed: @escaping (Bool) -> Void = { _ in },
         onPlay: @escaping (Episode) -> Void,
         @ViewBuilder header: () -> Header) {
        self.anime = anime
        self.episodes = episodes
        self.placeholders = placeholders
        self.lastWatched = lastWatched
        self.mode = mode
        self.backdrop = backdrop
        self.hero = hero
        self.wideArt = wideArt
        self.dimmed = dimmed
        self.onTitlePassed = onTitlePassed
        self.onPlay = onPlay
        self.header = header()
    }

    /// How far art at the top of the page reaches up under the navigation bar.
    private let rise: CGFloat = 120
    /// More of it above that, for a taller bar (unfolded): never a blank strip over the art.
    private let spare: CGFloat = 60
    /// How far the header rises into the hero's lower edge.
    private let overlap: CGFloat = 96

    /// The hero's height: tall on the narrow outer display (so it shows below the navigation
    /// bar), about 16:9 unfolded, never more than 460, nor so much of a low screen that the
    /// episodes are off it.
    private var heroHeight: CGFloat {
        let width = geometry.contentWidth > 0 ? geometry.contentWidth : 390
        return min(max(width * 0.68, 300), 460, geometry.height > 0 ? max(geometry.height * 0.56, rise + 16 + overlap) : 460)
    }

    /// Episodes the guide describes (a still or a description) are cards: unfolded always, with
    /// each one's description under it; folded, a season's worth (a long runner's thousand are
    /// compact tiles there).
    private var usesCards: Bool {
        let described = episodes.filter { $0.thumbnail != nil || $0.overview != nil }.count
        guard episodes.isEmpty || described * 2 >= episodes.count else { return false }
        return isWide || episodes.count <= 60
    }

    var body: some View {
        let cards = usesCards
        let metrics = FoldGridLayout.make(for: geometry, minCellWidth: cards ? (isWide ? 220 : 190) : minCellWidth,
                                          spacing: cards ? 16 : spacing, margin: margin, foldGap: foldGap,
                                          maxColumns: cards ? 5 : 12)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                    .frame(maxWidth: metrics.headerWidth ?? .infinity, alignment: .leading)
                    .padding(.horizontal, margin)
                    .padding(.top, max(heroHeight - rise - 16 - overlap, 0))

                LazyVGrid(columns: metrics.columns, alignment: .leading, spacing: cards ? 22 : spacing) {
                    if placeholders > 0, episodes.isEmpty {
                        ForEach(0..<placeholders, id: \.self) { _ in EpisodePlaceholder() }
                    }
                    ForEach(episodes, id: \.listID) { episode in
                        let download = downloads.item(anime, episode, mode)
                        Button { onPlay(episode) } label: {
                            if cards {
                                EpisodeCard(episode: episode,
                                            progress: history.progress(for: anime, episode: episode),
                                            isLastWatched: episode.number == lastWatched,
                                            download: download, fallbackArt: wideArt, showsOverview: isWide)
                            } else {
                                EpisodeCell(episode: episode,
                                            progress: history.progress(for: anime, episode: episode),
                                            isLastWatched: episode.number == lastWatched,
                                            download: download)
                            }
                        }
                        .buttonStyle(PressedStyle())
                        .contextMenu {
                            Button("Play", systemImage: "play") { onPlay(episode) }
                            switch download?.state {
                            case nil:
                                Button("Download", systemImage: "arrow.down.circle") {
                                    downloads.download(episode, of: anime, mode: mode)
                                }
                            case .failed?:
                                Button("Download Again", systemImage: "arrow.clockwise") {
                                    downloads.download(episode, of: anime, mode: mode)
                                }
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    if let download { downloads.remove(download.id) }
                                }
                            case .finished?:
                                Button("Remove Download", systemImage: "trash", role: .destructive) {
                                    if let download { downloads.remove(download.id) }
                                }
                            case .queued?, .downloading?:
                                Button("Pause Download", systemImage: "pause.circle") {
                                    if let download { downloads.pause(download.id) }
                                }
                                Button("Cancel Download", systemImage: "xmark.circle", role: .destructive) {
                                    if let download { downloads.remove(download.id) }
                                }
                            case .paused?:
                                Button("Resume Download", systemImage: "arrow.down.circle") {
                                    if let download { downloads.resume(download.id) }
                                }
                                Button("Cancel Download", systemImage: "xmark.circle", role: .destructive) {
                                    if let download { downloads.remove(download.id) }
                                }
                            }
                        } preview: {
                            // a long press: its still, title and description
                            EpisodePreview(episode: episode, fallbackArt: wideArt,
                                           progress: history.progress(for: anime, episode: episode))
                        }
                    }
                }
                .padding(.leading, metrics.leadingInset)
                .padding(.trailing, metrics.trailingInset)
                .opacity(dimmed ? 0.35 : 1)
                .allowsHitTesting(!dimmed)
                .animation(.smooth(duration: 0.25), value: dimmed)
            }
            .padding(.vertical, 16)
            // (only the phone folding: its measurements change as the bars come and go too, and
            // animating that slid rows in from wherever they'd have been)
            .animation(.smooth, value: geometry.foldMinX)
            .background(alignment: .top) {
                // the show's colours, and its art over them once that's in: the same space either way
                ZStack {
                    SoftImage(url: backdrop)
                        .opacity(0.45)
                        .overlay { LinearGradient(colors: [Color(.systemBackground).opacity(0), Color(.systemBackground)], startPoint: .top, endPoint: .bottom) }
                    if let hero { HeroBackdrop(url: hero, height: heroHeight + spare).transition(.opacity) }
                }
                .frame(height: heroHeight + spare)
                .animation(.easeOut(duration: 0.35), value: hero)
                .geometryGroup()
                .padding(.top, -rise - spare) // up under the navigation bar, however tall
                .ignoresSafeArea(.container, edges: .horizontal) // and under a bar at the side
            }
        }
        .onGeometryChange(for: FoldGeometry.self) { proxy in
            FoldGeometry.read(proxy)
        } action: { newValue in
            geometry = newValue
        }
        // the title's at the art's lower edge
        .onScrollGeometryChange(for: Bool.self) { [past = heroHeight - rise + 20] scroll in
            scroll.contentOffset.y + scroll.contentInsets.top > past
        } action: { _, passed in
            onTitlePassed(passed)
        }
    }
}

/// The show's wide art, sharp, across the top of its page: toned down a little under the status
/// and navigation bars (lighter in light mode, where the clock is black; darker in dark),
/// fading into the page below.
struct HeroBackdrop: View {
    let url: URL
    let height: CGFloat

    var body: some View {
        let page = Color(.systemBackground)
        RemoteImage(url: url) { Color.clear } failure: { Color.clear }
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .clipped()
            // the page drawn over it, more and more: the same as fading it out, for a tenth of the work
            .overlay {
                LinearGradient(stops: [.init(color: page.opacity(0.7), location: 0), .init(color: page.opacity(0.45), location: 0.17),
                                       .init(color: page.opacity(0), location: 0.42), .init(color: page.opacity(0), location: 0.5),
                                       .init(color: page.opacity(0.45), location: 0.75), .init(color: page, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
    }
}

/// An episode's card before there are episodes.
private struct EpisodePlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.fill.tertiary).aspectRatio(16 / 9, contentMode: .fit)
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(.fill.tertiary).frame(maxWidth: 170).frame(height: 11)
                Capsule().fill(.fill.quaternary).frame(width: 56, height: 9)
            }
        }
        .accessibilityHidden(true)
    }
}

struct EpisodeCell: View {
    let episode: Episode
    let progress: EpisodeProgress?
    let isLastWatched: Bool
    var download: DownloadItem?

    private var isFinished: Bool { progress?.isFinished ?? false }

    var body: some View {
        Text(episode.number)
            .font(.headline.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(isFinished ? .secondary : .primary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(.fill.tertiary, in: .rect(cornerRadius: 12))
            .overlay(alignment: .bottom) {
                if let progress, progress.fraction > 0.02, !isFinished {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(.tint)
                            .frame(width: max(proxy.size.width * progress.fraction, 4), height: 3)
                    }
                    .frame(height: 3)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isFinished {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.tint)
                        .padding(5)
                }
            }
            .overlay(alignment: .topLeading) {
                EpisodeDownloadBadge(download: download)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isLastWatched ? Color.accentColor : .clear, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: 12))
            .hoverEffect()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Episode \(episode.number)" + (episode.title.map { ", \($0)" } ?? ""))
            .accessibilityValue([isFinished ? "Watched" : progress.map { "\(Int($0.fraction * 100)) percent watched" },
                                 download?.state == .finished ? "Downloaded" : nil].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("episode.\(episode.number)")
    }
}

/// An episode's download, as a corner badge: done, how far along, or failed.
struct EpisodeDownloadBadge: View {
    var download: DownloadItem?
    var onArt = false

    var body: some View {
        switch download?.state {
        case .finished?:
            Image(systemName: "arrow.down.circle.fill")
                .font(.caption2)
                .foregroundStyle(onArt ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .padding(5)
        case .downloading?, .queued?, .paused?:
            Circle()
                .trim(from: 0, to: max(download.map { DownloadStore.shared.progress(of: $0) } ?? 0, 0.04))
                .stroke(download?.state == .paused ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .background(Circle().stroke(.quaternary, lineWidth: 2))
                .frame(width: 10, height: 10)
                .padding(6)
        case .failed?:
            Image(systemName: "exclamationmark.circle")
                .font(.caption2)
                .foregroundStyle(.orange)
                .padding(5)
        case nil:
            EmptyView()
        }
    }
}

/// An episode as a card: its still (with how far you've got), its number and title, and
/// unfolded (where there's room) its description under it. A long runner's episodes are
/// `EpisodeCell` tiles on the outer display.
struct EpisodeCard: View {
    let episode: Episode
    let progress: EpisodeProgress?
    let isLastWatched: Bool
    var download: DownloadItem?
    /// Wide art for an episode without a still of its own (the show's background).
    var fallbackArt: URL?
    /// Its description under its title.
    var showsOverview = false

    private var isFinished: Bool { progress?.isFinished ?? false }

    var body: some View {
        let lines = EpisodeLines(episode, progress: progress, isCurrent: false)
        VStack(alignment: .leading, spacing: 8) {
            RemoteImage(url: episode.thumbnail ?? fallbackArt) {
                Rectangle().fill(.fill.tertiary)
            } failure: {
                Rectangle().fill(.fill.tertiary)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                // no still of its own: the number, large, over the show's art
                if episode.thumbnail == nil {
                    ZStack {
                        Color.black.opacity(0.35)
                        Text(episode.number)
                            .font(.title2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                } else if isFinished {
                    Color.black.opacity(0.3) // watched: a little dimmer
                }
            }
            .overlay(alignment: .bottom) {
                if let progress, progress.fraction > 0.02, !isFinished {
                    ProgressLine(fraction: progress.fraction).padding(8)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isFinished {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .tint)
                        .padding(6)
                }
            }
            .overlay(alignment: .topLeading) {
                EpisodeDownloadBadge(download: download, onArt: true)
            }
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .modifier(ArtEdge(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isLastWatched ? Color.accentColor : .clear, lineWidth: 2.5)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(lines.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(isFinished ? .secondary : .primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let meta = lines.meta {
                    Text(meta).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsOverview, let overview = episode.overview {
                Text(overview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .contentShape(.rect)
        .hoverEffect()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Episode \(episode.number)" + (episode.title.map { ", \($0)" } ?? ""))
        .accessibilityValue([isFinished ? "Watched" : progress.map { "\(Int($0.fraction * 100)) percent watched" },
                             download?.state == .finished ? "Downloaded" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("episode.\(episode.number)")
    }
}
