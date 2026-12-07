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

/// Shows a show (in the detail column, or pushed on the outer display).
typealias OpenAnime = @MainActor (Anime) -> Void

/// What the detail column of Home and Browse can show.
nonisolated enum BrowseRoute: Hashable, Sendable {
    case anime(Anime)
    case category(BrowseCategory)
    case genres
}

/// Handed to the leading column: shows a route in the detail column.
struct BrowseNavigator {
    /// What the detail column shows now (for highlighting the row that opened it).
    let selection: BrowseRoute?
    let show: @MainActor (BrowseRoute) -> Void

    func open(_ anime: Anime) { show(.anime(anime)) }
    func open(_ category: BrowseCategory) { show(.category(category)) }
}

/// Home and Browse: a feed or category list in the leading column, and everything it opens
/// (a show, a category grid, the genre list) in the detail column, which owns the only
/// navigation stack. That's the layout NavigationSplitView is built for: on iPhone Duo's inner
/// display the two columns sit either side of the fold; on the outer display they collapse into
/// one stack with the usual back navigation. (A second stack inside the leading column made the
/// show page rebuild over and over, restarting its episode load.)
struct BrowseSplitView<Root: View>: View {
    let placeholder: String
    let root: (BrowseNavigator) -> Root

    @State private var selection: BrowseRoute?
    @State private var path: [BrowseRoute] = []
    @State private var column: NavigationSplitViewColumn = .sidebar

    init(placeholder: String, @ViewBuilder root: @escaping (BrowseNavigator) -> Root) {
        self.placeholder = placeholder
        self.root = root
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            root(BrowseNavigator(selection: selection, show: { route in show(route) }))
        } detail: {
            NavigationStack(path: $path) {
                Group {
                    if let selection {
                        destination(selection)
                    } else {
                        ContentUnavailableView("Pick a Show", systemImage: "play.rectangle.on.rectangle",
                                               description: Text(placeholder))
                    }
                }
                .navigationDestination(for: BrowseRoute.self) { route in
                    destination(route)
                }
            }
        }
    }

    /// From the leading column: replaces what the detail column shows.
    private func show(_ route: BrowseRoute) {
        path = []
        selection = route
        column = .detail
    }

    @ViewBuilder
    private func destination(_ route: BrowseRoute) -> some View {
        switch route {
        case .anime(let anime):
            AnimeDetailView(anime: anime)
                .id(anime.id)
        case .category(let category):
            CategoryGridView(category: category, open: { anime in path.append(.anime(anime)) })
                .id(category.id)
        case .genres:
            GenreListView(openCategory: { category in path.append(.category(category)) })
        }
    }
}
