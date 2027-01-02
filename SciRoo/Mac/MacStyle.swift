#if os(macOS)
import SwiftUI

// What the Mac's pages are made of.

enum MacMetrics {
    /// From the sides of a page.
    static let margin: CGFloat = 28
    /// Between cards.
    static let gap: CGFloat = 20
    /// A picture's corners.
    static let corner: CGFloat = 10
    /// Posters in a grid: as many as fit.
    static let posters = [GridItem(.adaptive(minimum: 148, maximum: 210), spacing: gap, alignment: .top)]
}

// MARK: - Buttons

/// A button on a picture: white for the one thing to do, dark glass for the rest.
struct ArtButtonStyle: ButtonStyle {
    var isMain = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isMain: isMain) }

    private struct Face: View {
        let configuration: Configuration
        let isMain: Bool
        @State private var isUnder = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(isMain ? .black : .white)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(isMain ? AnyShapeStyle(.white.opacity(isUnder ? 1 : 0.92)) : AnyShapeStyle(.white.opacity(isUnder ? 0.3 : 0.2)), in: .capsule)
                .contentShape(.capsule)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .opacity(isEnabled ? 1 : 0.5)
                .animation(.easeOut(duration: 0.12), value: isUnder)
                .animation(.spring(duration: 0.2), value: configuration.isPressed)
                .onPointer { isUnder = $0 }
        }
    }
}

/// An icon that lights up under the pointer.
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 30
    var isOn = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, size: size, isOn: isOn) }

    private struct Face: View {
        let configuration: Configuration
        let size: CGFloat
        let isOn: Bool
        @State private var isUnder = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .frame(width: size, height: size)
                .background(.primary.opacity(configuration.isPressed ? 0.22 : isUnder || isOn ? 0.13 : 0), in: .circle)
                .contentShape(.circle)
                .opacity(isEnabled ? 1 : 0.35)
                .animation(.easeOut(duration: 0.12), value: isUnder)
                .onPointer { isUnder = $0 && isEnabled }
        }
    }
}

/// Play, on a card the pointer's over.
struct CardPlay: View {
    let anime: Anime
    var size: CGFloat = 36
    @Environment(QuickPlay.self) private var quickPlay
    @Environment(HistoryStore.self) private var history
    @Environment(PlayerPresenter.self) private var presenter

    var body: some View {
        Button { quickPlay.play(anime, history: history, in: presenter) } label: {
            Group {
                if quickPlay.opening == anime.id {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "play.fill").font(.system(size: size * 0.38, weight: .bold)).offset(x: 1)
                }
            }
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
            .environment(\.colorScheme, .dark)
        }
        .buttonStyle(.plain)
        .help("Play \(anime.title)")
        .accessibilityLabel("Play \(anime.title)")
    }
}

// MARK: - Cards

/// What's done with a show from its card.
struct ShowActions: View {
    let anime: Anime
    @Environment(QuickPlay.self) private var quickPlay
    @Environment(HistoryStore.self) private var history
    @Environment(PlayerPresenter.self) private var presenter

    var body: some View {
        Button("Play", systemImage: "play") { quickPlay.play(anime, history: history, in: presenter) }
        OpenInNewWindowButton(anime: anime)
        Divider()
        Button("Copy Title", systemImage: "doc.on.doc") { Clipboard.copy(anime.title) }
        if history.entry(for: anime) != nil {
            Button("Remove from History", systemImage: "trash", role: .destructive) { history.remove(anime) }
        }
    }
}

/// A show in a row or a grid: its poster, which comes forward under the pointer with Play on it, and
/// its name. A click opens its page.
struct MacPoster: View {
    let anime: Anime
    var title: String
    var caption: String?
    /// Along a row; nil to fill a grid's cell.
    var width: CGFloat?
    var route: BrowseRoute?
    @State private var isUnder = false
    @Environment(QuickPlay.self) private var quickPlay

    init(_ item: BrowseItem, showsCaption: Bool = true, width: CGFloat? = nil) {
        anime = item.anime
        title = item.seriesTitle ?? item.anime.title
        caption = showsCaption ? item.caption : nil
        self.width = width
    }

    init(anime: Anime, title: String, caption: String?, width: CGFloat? = nil, route: BrowseRoute? = nil) {
        self.anime = anime
        self.title = title
        self.caption = caption
        self.width = width
        self.route = route
    }

    var body: some View {
        let isBusy = quickPlay.opening == anime.id, isForward = isUnder || isBusy
        VStack(alignment: .leading, spacing: 9) {
            NavigationLink(value: route ?? .anime(anime)) {
                PosterImage(anime: anime, cornerRadius: MacMetrics.corner)
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .frame(height: width.map { $0 * 1.5 }) // (along a row, the same whatever its name's length)
                    .overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                            .clipShape(.rect(cornerRadius: MacMetrics.corner, style: .continuous))
                            .opacity(isForward ? 1 : 0)
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .overlay(alignment: .bottomLeading) {
                if isForward { CardPlay(anime: anime).padding(10).transition(.opacity.combined(with: .scale(scale: 0.8))) }
            }
            .scaleEffect(isForward ? 1.035 : 1)
            .shadow(color: .black.opacity(isForward ? 0.35 : 0.12), radius: isForward ? 16 : 4, y: isForward ? 9 : 2)
            .accessibilityLabel(title)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(caption == nil ? 2 : 1)
                    .truncationMode(.tail)
                if let caption, !caption.isEmpty {
                    Text(caption).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(title)
            .accessibilityHidden(true)
        }
        .frame(width: width)
        .animation(.spring(duration: 0.28, bounce: 0.18), value: isForward)
        .onPointer { isUnder = $0 }
        .contextMenu { ShowActions(anime: anime) }
    }
}

/// Posters in grey where a grid's will be.
struct MacPosterPlaceholders: View {
    var count = 18

    var body: some View {
        LazyVGrid(columns: MacMetrics.posters, alignment: .leading, spacing: 26) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 9) {
                    RoundedRectangle(cornerRadius: MacMetrics.corner, style: .continuous).fill(.fill.tertiary).aspectRatio(2 / 3, contentMode: .fit)
                    Capsule().fill(.fill.tertiary).frame(width: 96, height: 10)
                }
            }
        }
        .modifier(ComesIn())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}

/// An episode to go on with: its still, how much is left, and Play under the pointer. A click plays.
struct MacResumeCard: View {
    let entry: HistoryEntry
    var width: CGFloat?
    @Environment(HistoryStore.self) private var history
    @Environment(QuickPlay.self) private var quickPlay
    @Environment(PlayerPresenter.self) private var presenter
    @State private var guide: EpisodeGuide.Guide?
    @State private var isUnder = false

    /// The one left off, or the one after it once that's been seen.
    private var next: (number: String, info: EpisodeGuide.Entry?, progress: EpisodeProgress?) {
        let progress = history.progress(for: entry.anime, episode: Episode(id: "", number: entry.lastEpisode))
        let last = Int(entry.lastEpisode)
        if progress?.isFinished == true, let last,
           let after = guide?.aired(by: EpisodeGuide.today).first(where: { $0.number == last + 1 }) {
            return (String(after.number), after, nil)
        }
        return (entry.lastEpisode, guide?.entries.first { $0.number == last }, progress)
    }

    var body: some View {
        let next = next, anime = entry.anime
        let left = next.progress.flatMap { $0.fraction > 0.02 && !$0.isFinished ? max(Int((($0.duration - $0.position) / 60).rounded()), 1) : nil }
        let isBusy = quickPlay.opening == anime.id, isForward = isUnder || isBusy
        VStack(alignment: .leading, spacing: 9) {
            Button { quickPlay.play(anime, history: history, in: presenter) } label: {
                RemoteImage(url: next.info?.image ?? SeriesPosterStore.shared.fanart(for: anime) ?? anime.poster) {
                    Rectangle().fill(.fill.tertiary)
                } failure: {
                    MonogramArtwork(title: anime.title)
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay { Color.black.opacity(isForward ? 0.32 : 0) }
                .overlay {
                    if isForward {
                        Group {
                            if isBusy { ProgressView() } else { Image(systemName: "play.fill").font(.system(size: 18, weight: .bold)).offset(x: 1) }
                        }
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .glassEffect(.regular, in: .circle)
                        .environment(\.colorScheme, .dark)
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    }
                }
                .overlay(alignment: .bottom) {
                    if let progress = next.progress, left != nil { ProgressFoot(fraction: progress.fraction) }
                }
                .clipShape(.rect(cornerRadius: MacMetrics.corner, style: .continuous))
                .modifier(ArtEdge(cornerRadius: MacMetrics.corner))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .scaleEffect(isForward ? 1.025 : 1)
            .shadow(color: .black.opacity(isForward ? 0.3 : 0.1), radius: isForward ? 14 : 4, y: isForward ? 8 : 2)
            .accessibilityLabel("Play \(anime.title), episode \(next.number)")
            NavigationLink(value: BrowseRoute.anime(anime)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(anime.title).font(.system(size: 13, weight: .medium))
                    Text(["Episode \(next.number)", left.map { "\($0) min left" } ?? next.info?.title].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Go to \(anime.title)")
        }
        .frame(width: width)
        .animation(.spring(duration: 0.28, bounce: 0.18), value: isForward)
        .onPointer { isUnder = $0 }
        .contextMenu { ShowActions(anime: anime) }
        .task(id: anime.id) {
            SeriesPosterStore.shared.request(anime)
            guard let id = anime.malID ?? MALIDMemo.shared.malID(for: anime.id) else { return }
            guide = await EpisodeGuide.guide(malID: id)
        }
    }
}

/// How far you got along the foot of a picture, on a little shade (it's lost on a bright one).
struct ProgressFoot: View {
    let fraction: Double
    var inset: CGFloat = 10

    var body: some View {
        ProgressLine(fraction: fraction)
            .padding(.horizontal, inset)
            .padding(.bottom, inset)
            .padding(.top, 26)
            .background { LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom) }
    }
}

// MARK: - Sections

/// A part of a page under its name, which leads to all of it when there's more.
struct MacSection<Content: View>: View {
    let title: String
    var subtitle: String?
    var destination: BrowseRoute?
    @ViewBuilder let content: () -> Content
    @State private var isUnder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let destination {
                    NavigationLink(value: destination) {
                        HStack(spacing: 5) {
                            name
                            Image(systemName: "chevron.forward").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary).offset(x: isUnder ? 3 : 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .onPointer { isUnder = $0 }
                    .animation(.easeOut(duration: 0.15), value: isUnder)
                } else {
                    name
                }
                if let subtitle { Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, MacMetrics.margin)
            content()
        }
    }

    private var name: some View {
        Text(title).font(.system(size: 19, weight: .bold)).accessibilityAddTraits(.isHeader)
    }
}

/// Cards side by side, with arrows at its ends.
struct MacRow<Content: View>: View {
    var spacing = MacMetrics.gap
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: spacing) { content() }
                .scrollTargetLayout()
                .padding(.vertical, 12) // (a card coming forward, and its shadow)
        }
        .contentMargins(.horizontal, MacMetrics.margin, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.never)
        .modifier(RowArrows())
        .padding(.vertical, -12)
    }
}

extension View {
    /// A page's own things to do, to the right of the window's bar beside the search field.
    func macBar<Items: ToolbarContent>(@ToolbarContentBuilder _ items: () -> Items) -> some View {
        toolbar { ToolbarSpacer(.flexible, placement: .primaryAction); items() }
    }

    func macBar() -> some View { toolbar { ToolbarSpacer(.flexible, placement: .primaryAction) } }
}

/// A page's name at its top, large, with what's in it.
struct MacPageTitle: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }
    }
}
#endif
