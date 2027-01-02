#if os(iOS)
import SwiftUI

/// AniList's lists and genres, each a tile in its own colour with a show from it leaning out of the
/// corner: found by eye before it's read.
struct BrowseView: View {
    @Environment(BrowseStore.self) private var store
    @Environment(\.isWideLayout) private var isWide

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(title: "Discover")
                    CategoryTiles(categories: BrowseCategory.discover, height: isWide ? 124 : 112, across: isWide ? 3 : 2)
                }
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(title: "Genres")
                    CategoryTiles(categories: store.genres, height: 84, across: isWide ? 4 : 2)
                }
            }
            .padding(.vertical, 8)
        }
        .navigationTitle("Browse")
    }
}

/// Tiles in columns.
struct CategoryTiles: View {
    let categories: [BrowseCategory]
    let height: CGFloat
    let across: Int
    @Environment(BrowseStore.self) private var store

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: across), spacing: 12) {
            ForEach(categories) { category in
                NavigationLink(value: BrowseRoute.category(category)) {
                    CategoryTile(category: category, art: store.art[category.path], height: height)
                }
                .buttonStyle(PressedStyle())
            }
        }
        .padding(.horizontal, 20)
        .task { await store.loadArt() }
    }
}

/// A list in its own colour, and the cover of a show in it.
struct CategoryTile: View {
    let category: BrowseCategory
    var art: CategoryArt?
    let height: CGFloat

    /// A list's own; a genre's from its place among them, so neighbours differ.
    private var hue: Double {
        switch category {
        case .trending: 0.94
        case .thisSeason: 0.07
        case .nextSeason: 0.51
        case .popular: 0.995
        case .topRated: 0.70
        case .movies: 0.61
        default: (Double(BrowseCategory.genres.firstIndex(of: category) ?? 0) * 0.381966 + 0.58).truncatingRemainder(dividingBy: 1)
        }
    }

    var body: some View {
        // (deep enough for white words whatever the hue: from yellow to cyan, darker than the rest)
        let bright = 0.74 - 0.18 * max(0, 1 - abs(hue - 0.32) / 0.3)
        let cover = CGSize(width: height * 0.62, height: height * 0.9)
        Text(category.title)
            .font(height > 100 ? .headline : .subheadline.weight(.bold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .multilineTextAlignment(.leading)
            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
            .padding(14)
            .padding(.trailing, cover.width * 0.72)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .bottomLeading)
            .background(alignment: .bottomTrailing) {
                Group {
                    if let art {
                        RemoteImage(url: art.cover) { Color.clear } failure: { Color.clear }
                            .frame(width: cover.width, height: cover.height)
                            .clipShape(.rect(cornerRadius: 8, style: .continuous))
                            .shadow(color: .black.opacity(0.35), radius: 8, x: -2, y: 3)
                            .rotationEffect(.degrees(14))
                            .offset(x: cover.width * 0.14, y: cover.height * 0.16)
                            .transition(.opacity.combined(with: .offset(x: 20, y: 12)))
                    } else if !category.isGenre {
                        Image(systemName: category.symbol)
                            .symbolVariant(.fill)
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                            .padding(14)
                    }
                }
                .accessibilityHidden(true)
            }
            .animation(.smooth(duration: 0.4), value: art)
            .background {
                LinearGradient(colors: [Color(hue: hue, saturation: 0.62, brightness: min(bright + 0.14, 1)), Color(hue: hue, saturation: 0.78, brightness: bright - 0.12)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .clipShape(.rect(cornerRadius: 18, style: .continuous))
            .contentShape(.rect(cornerRadius: 18))
            .hoverEffect()
    }
}
#endif
