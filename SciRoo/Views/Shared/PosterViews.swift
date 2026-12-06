import SwiftUI

/// Cover art from the listing, or the generated monogram when there's none (or it fails to load).
/// It fills whatever frame it's given; callers set the size or aspect ratio.
struct PosterImage: View {
    let anime: Anime
    /// A different image of the same show (the spotlight banner).
    var url: URL?
    var cornerRadius: CGFloat = 10

    var body: some View {
        Color.clear
            .overlay {
                if let source = url ?? anime.poster {
                    AsyncImage(url: source, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        case .failure:
                            MonogramArtwork(title: anime.title)
                        default:
                            Rectangle().fill(.fill.tertiary)
                        }
                    }
                } else {
                    MonogramArtwork(title: anime.title)
                }
            }
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The monogram gradient at any size.
struct MonogramArtwork: View {
    let title: String

    var body: some View {
        let hash = title.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        let hue = Double(hash % 360) / 360
        LinearGradient(colors: [Color(hue: hue, saturation: 0.65, brightness: 0.85),
                                Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.55)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                Text(title.first.map { String($0).uppercased() } ?? "?")
                    .font(.system(size: 200, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.05)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(8)
            }
    }
}

/// A 2:3 poster with its title, as used in rows and grids.
struct PosterCard: View {
    let item: BrowseItem
    /// Fixed width in horizontal rows; nil to fill a grid cell.
    var width: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PosterImage(anime: item.anime)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) {
                        if let rank = item.rank { Badge(text: "#\(rank)", prominent: true) }
                        if item.isAdult { Badge(text: "18+", prominent: false) }
                    }
                    .padding(6)
                }
                .overlay(alignment: .bottomLeading) {
                    EpisodeTicks(item: item).padding(6)
                }
            Text(item.anime.title)
                .font(.footnote.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            if let type = item.type {
                Text(type)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: width)
        .contentShape(.rect)
        .hoverEffect()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.anime.title)
        .accessibilityValue(item.summary)
        .accessibilityAddTraits(.isButton)
    }
}

/// Sub/dub episode counts over the poster, like the site shows them.
struct EpisodeTicks: View {
    let item: BrowseItem

    var body: some View {
        if item.sub != nil || item.dub != nil {
            HStack(spacing: 6) {
                if let sub = item.sub { Label("\(sub)", systemImage: "captions.bubble.fill") }
                if let dub = item.dub { Label("\(dub)", systemImage: "mic.fill") }
            }
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.black.opacity(0.6), in: .capsule)
        }
    }
}

private struct Badge: View {
    let text: String
    let prominent: Bool

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(prominent ? AnyShapeStyle(.tint) : AnyShapeStyle(.red.opacity(0.85)), in: .capsule)
    }
}

/// Shows a show in the detail column (or pushes it on the outer display).
typealias OpenAnime = @MainActor (Anime) -> Void

/// Marker value for the full genre list.
nonisolated struct GenreIndex: Hashable, Sendable {}

/// Home and Browse: a feed or category list on the leading side and the chosen show beside it.
/// On iPhone Duo's inner display the two columns sit either side of the fold; on the outer
/// display they collapse into one stack and choosing a show pushes it.
struct BrowseSplitView<Root: View>: View {
    let placeholder: String
    let root: (_ open: @escaping OpenAnime) -> Root

    @State private var selection: Anime?
    @State private var column: NavigationSplitViewColumn = .sidebar

    init(placeholder: String, @ViewBuilder root: @escaping (_ open: @escaping OpenAnime) -> Root) {
        self.placeholder = placeholder
        self.root = root
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            NavigationStack {
                root({ anime in open(anime) })
                    .navigationDestination(for: BrowseCategory.self) { category in
                        CategoryGridView(category: category, open: { anime in open(anime) })
                    }
                    .navigationDestination(for: GenreIndex.self) { _ in
                        GenreListView()
                    }
            }
        } detail: {
            if let selection {
                AnimeDetailView(anime: selection)
                    .id(selection.id)
            } else {
                ContentUnavailableView("Pick a Show", systemImage: "play.rectangle.on.rectangle",
                                       description: Text(placeholder))
            }
        }
    }

    private func open(_ anime: Anime) {
        selection = anime
        column = .detail
    }
}
