#if os(iOS)
import SwiftUI

/// A show across iPhone Duo's inner display: what it is on the page to the left of the hinge, its
/// episodes down the one to the right, each scrolling by itself.
struct ShowSpread<About: View, Beside: View>: View {
    /// The show's wide art, sharp along the top; until it's in, another picture's colours.
    let art: URL?
    let backdrop: URL?
    @ViewBuilder let about: About
    @ViewBuilder let beside: Beside

    /// What the system keeps along the top: the art goes up behind it.
    @State private var top: CGFloat = 24

    private static var artHeight: CGFloat { 300 }

    var body: some View {
        Spread {
            ScrollView {
                about
                    .padding(.leading, RowFit.margin)
                    .padding(.top, 124)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(alignment: .top) { picture.padding(.top, -top) }
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectHidden(for: .top) // (it's a picture up there)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top.settled } action: { top = $0 }
        } trailing: {
            beside
        }
    }

    /// As far as the middle of the hinge; pulled down, it grows to the top of the screen.
    private var picture: some View {
        let page = Color(.systemBackground)
        return ZStack {
            SoftImage(url: backdrop)
                .opacity(0.45)
                .overlay { LinearGradient(colors: [page.opacity(0), page], startPoint: .top, endPoint: .bottom) }
            if let art {
                Color.clear
                    .overlay(alignment: .top) { RemoteImage(url: art) { Color.clear } failure: { Color.clear } }
                    .clipped()
                    // the page over it, more and more: whole by where the title is
                    .overlay {
                        LinearGradient(stops: [.init(color: page.opacity(0), location: 0.34), .init(color: page.opacity(0.62), location: 0.6),
                                               .init(color: page.opacity(0.92), location: 0.78), .init(color: page, location: 0.96)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .transition(.opacity)
            }
        }
        .frame(height: Self.artHeight)
        .visualEffect { content, proxy in
            let pulled = max(proxy.frame(in: .scrollView(axis: .vertical)).minY, 0)
            return content.scaleEffect(1 + pulled / max(proxy.size.height, 1), anchor: .bottom)
        }
        .padding(.trailing, -20)
        .animation(.easeOut(duration: 0.35), value: art)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The episodes down a page: each one's still, its name, how long it is or what's left, and what
/// it's about. It opens at the one to go on with.
struct EpisodeRows<Bar: View>: View {
    let anime: Anime
    let episodes: [Episode]
    /// Rows in grey while the episodes are on their way.
    let placeholders: Int
    let lastWatched: String?
    let mode: AudioMode
    var wideArt: URL?
    /// The episodes are the last season's, the next ones on their way: dimmed, not tappable.
    var dimmed = false
    let onPlay: (Episode) -> Void
    /// Over the list: which season's they are, and so on.
    @ViewBuilder let bar: (_ go: @escaping (Int) -> Void) -> Bar

    /// The season it's been put at the right place in.
    @State private var placedFor: String?

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if placeholders > 0, episodes.isEmpty {
                        ForEach(0..<placeholders, id: \.self) { _ in EpisodeRowPlaceholder() }
                    }
                    ForEach(episodes, id: \.listID) { episode in
                        EpisodeButton(anime: anime, episode: episode, mode: mode, wideArt: wideArt, onPlay: onPlay) { progress, download in
                            EpisodeRow(episode: episode, progress: progress, isLastWatched: episode.number == lastWatched, download: download, fallbackArt: wideArt)
                        }
                    }
                }
                .padding(.trailing, RowFit.margin - EpisodeRow.inset)
                .padding(.leading, -EpisodeRow.inset)
                .padding(.bottom, 12)
                .opacity(dimmed ? 0.35 : 1)
                .allowsHitTesting(!dimmed)
                .animation(.smooth(duration: 0.25), value: dimmed)
            }
            .safeAreaBar(edge: .top, spacing: 4) {
                bar { index in
                    guard episodes.indices.contains(index) else { return }
                    withAnimation(.smooth(duration: 0.35)) { reader.scrollTo(episodes[index].listID, anchor: .top) }
                }
                .padding(.trailing, RowFit.margin)
                .padding(.vertical, 4)
            }
            .onChange(of: dimmed ? nil : episodes.first?.listID, initial: true) { _, first in
                guard let first else { return }
                // the same season the other way round: from its top
                guard placedFor != anime.id else { return reader.scrollTo(first, anchor: .top) }
                placedFor = anime.id
                let index = episodes.firstIndex { $0.number == lastWatched } ?? 0
                Task { reader.scrollTo(episodes[index > 2 ? index : 0].listID, anchor: .top) } // (once it's laid out)
            }
        }
    }
}

struct EpisodeRow: View {
    static let inset: CGFloat = 8
    let episode: Episode
    let progress: EpisodeProgress?
    let isLastWatched: Bool
    var download: DownloadItem?
    /// Wide art for an episode without a still of its own (the show's background).
    var fallbackArt: URL?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isFinished: Bool { progress?.isFinished ?? false }

    var body: some View {
        let lines = EpisodeLines(episode, progress: progress, isCurrent: false)
        HStack(alignment: .top, spacing: 12) {
            RemoteImage(url: episode.thumbnail ?? fallbackArt) { Rectangle().fill(.fill.tertiary) } failure: { Rectangle().fill(.fill.tertiary) }
                .frame(width: 144, height: 81)
                .overlay {
                    // no still of its own: the number, large, over the show's art
                    if episode.thumbnail == nil {
                        ZStack {
                            Color.black.opacity(0.35)
                            Text(episode.number).font(.title2.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                        }
                    } else if isFinished {
                        Color.black.opacity(0.3) // watched: a little dimmer
                    }
                }
                .overlay(alignment: .bottom) {
                    if let progress, progress.fraction > 0.02, !isFinished { ProgressLine(fraction: progress.fraction).padding(7) }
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
                .overlay(alignment: .topLeading) { EpisodeDownloadBadge(download: download, onArt: true) }
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .modifier(ArtEdge(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(lines.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isFinished ? .secondary : .primary)
                    .lineLimit(2)
                    .layoutPriority(2)
                if let meta = lines.meta {
                    Text(meta)
                        .font(.caption.weight(isLastWatched ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(isLastWatched ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if let overview = episode.overview {
                    Text(overview).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: dynamicTypeSize.isAccessibilitySize ? nil : 81, alignment: .topLeading) // (level with its still)
        }
        .padding(Self.inset)
        .background {
            if isLastWatched { RoundedRectangle(cornerRadius: 12 + Self.inset, style: .continuous).fill(.tint.opacity(0.12)) }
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

/// An episode's row before there are episodes.
private struct EpisodeRowPlaceholder: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.fill.tertiary).frame(width: 144, height: 81)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(.fill.tertiary).frame(maxWidth: 150).frame(height: 11)
                Capsule().fill(.fill.quaternary).frame(width: 56, height: 9)
            }
            .padding(.top, 4)
        }
        .padding(EpisodeRow.inset)
        .accessibilityHidden(true)
    }
}
#endif
