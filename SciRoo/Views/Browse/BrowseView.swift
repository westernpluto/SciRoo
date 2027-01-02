#if os(iOS)
import SwiftUI

/// AniList's lists and genres, each a tile in its own colour with a show from it leaning out of the
/// corner: found by eye before it's read. Unfolded, the lists are on one page and every genre on the
/// other, all of them on the screen at once.
struct BrowseView: View {
    @Environment(BrowseStore.self) private var store
    @Environment(\.screenShape) private var shape

    var body: some View {
        Group {
            if shape.isSpread {
                Spread {
                    TilePage(title: "Discover", categories: BrowseCategory.discover, across: 2, trailing: 0)
                } trailing: {
                    TilePage(title: "Genres", categories: store.genres, across: 3, leading: 0)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        VStack(alignment: .leading, spacing: 12) {
                            if shape.hasSideBar { PageHeading(title: "Discover").padding(.horizontal, RowFit.margin) } else { SectionTitle(title: "Discover") }
                            CategoryTiles(categories: BrowseCategory.discover, height: shape.isWide ? 124 : 88, across: shape.isWide ? 3 : 2)
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            SectionTitle(title: "Genres")
                            CategoryTiles(categories: store.genres, height: shape.isWide ? 84 : 62, across: shape.isWide ? 4 : 3)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .pageTitle("Browse", isLarge: true)
        .task { await store.loadArt() }
    }
}

/// A page of tiles as tall as it takes to fill it (or to be read, if that's taller: then it scrolls).
struct TilePage: View {
    let title: String
    let categories: [BrowseCategory]
    let across: Int
    var leading = RowFit.margin
    var trailing = RowFit.margin
    @State private var height: CGFloat = 611

    private static let heading: CGFloat = 46

    var body: some View {
        let rows = CGFloat((categories.count + across - 1) / across)
        let tile = max((height - 4 - Self.heading - CategoryTiles.gap * (rows - 1)) / rows, 56).rounded(.down)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageHeading(title: title).frame(height: Self.heading, alignment: .topLeading)
                CategoryTiles(categories: categories, height: tile, across: across, margin: 0)
            }
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .padding(.top, 4)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollClipDisabled()
        .onGeometryChange(for: CGFloat.self) { $0.size.height.settled } action: { height = $0 }
    }
}

/// Tiles in columns.
struct CategoryTiles: View {
    static let gap: CGFloat = 10
    let categories: [BrowseCategory]
    let height: CGFloat
    let across: Int
    var margin = RowFit.margin
    @Environment(\.screenShape) private var shape
    @Environment(BrowseStore.self) private var store
    /// Three to the width of a phone, or of one of two pages.
    private var isNarrow: Bool { across > 2 && (!shape.isWide || shape.isSpread) }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: across), spacing: Self.gap) {
            ForEach(categories) { category in
                NavigationLink(value: BrowseRoute.category(category)) {
                    CategoryTile(category: category, art: store.art[category.path], height: height, isNarrow: isNarrow)
                }
                .buttonStyle(PressedStyle())
            }
        }
        .padding(.horizontal, margin)
        .task { await store.loadArt() }
    }
}

/// A list in its own colour, and the cover of a show in it.
struct CategoryTile: View {
    let category: BrowseCategory
    var art: CategoryArt?
    let height: CGFloat
    /// Too narrow for its name beside the cover: the name has the top to itself, the cover the corner
    /// under it.
    var isNarrow = false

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
        let isLow = height < 72
        let coverHeight = isNarrow ? min(height * (isLow ? 1.04 : 0.78), 96) : height * 0.9
        let cover = CGSize(width: coverHeight * 0.69, height: coverHeight)
        Text(category.title)
            .font(height > 140 && !isNarrow ? .title3.bold() : height > 86 && !isNarrow ? .headline : isLow && isNarrow ? .footnote.weight(.bold) : .subheadline.weight(.bold))
            .foregroundStyle(.white)
            .lineLimit(category.title.contains(" ") ? 2 : 1) // (one word stays whole: "Psychological")
            .minimumScaleFactor(0.7)
            .multilineTextAlignment(.leading)
            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
            .padding(isNarrow ? 10 : 14)
            .padding(.trailing, isNarrow ? 0 : cover.width * 0.72)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: isNarrow ? .topLeading : .bottomLeading)
            .background(alignment: .bottomTrailing) {
                Group {
                    if let art {
                        RemoteImage(url: art.cover) { Color.clear } failure: { Color.clear }
                            .frame(width: cover.width, height: cover.height)
                            .clipShape(.rect(cornerRadius: 8, style: .continuous))
                            .shadow(color: .black.opacity(0.35), radius: 8, x: -2, y: 3)
                            .rotationEffect(.degrees(14))
                            .offset(x: cover.width * 0.14, y: cover.height * (isNarrow && isLow ? 0.42 : 0.16))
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
            .clipShape(.rect(cornerRadius: isLow ? 14 : 18, style: .continuous))
            .contentShape(.rect(cornerRadius: isLow ? 14 : 18))
            .hoverEffect()
            .dynamicTypeSize(...(isNarrow ? DynamicTypeSize.xLarge : .accessibility1)) // (it has the size it has)
    }
}
#endif
