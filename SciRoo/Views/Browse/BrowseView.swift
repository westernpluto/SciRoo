import SwiftUI

/// AniList's lists as a grid of coloured tiles, then its genres as chips. Two tiles across folded,
/// three unfolded.
struct BrowseView: View {
    @Environment(BrowseStore.self) private var store
    @Environment(\.isWideLayout) private var isWide

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(title: "Discover")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: isWide ? 3 : 2), spacing: 12) {
                        ForEach(BrowseCategory.discover) { category in
                            NavigationLink(value: BrowseRoute.category(category)) {
                                CategoryTile(category: category)
                            }
                            .buttonStyle(PressedStyle())
                        }
                    }
                    .padding(.horizontal, 20)
                }
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(title: "Genres")
                    GenreChips(genres: store.genres)
                        .padding(.horizontal, 20)
                }
            }
            .padding(.vertical, 8)
        }
        .navigationTitle("Browse")
    }
}

/// A list in its own colour, its symbol in the corner.
private struct CategoryTile: View {
    let category: BrowseCategory
    @Environment(\.isWideLayout) private var isWide

    private var colors: [Color] {
        switch category {
        case .trending: [Color(red: 0.95, green: 0.35, blue: 0.55), Color(red: 0.80, green: 0.16, blue: 0.42)]
        case .thisSeason: [Color(red: 0.98, green: 0.62, blue: 0.28), Color(red: 0.87, green: 0.38, blue: 0.16)]
        case .nextSeason: [Color(red: 0.25, green: 0.72, blue: 0.74), Color(red: 0.08, green: 0.48, blue: 0.60)]
        case .popular: [Color(red: 0.94, green: 0.36, blue: 0.33), Color(red: 0.72, green: 0.15, blue: 0.20)]
        case .topRated: [Color(red: 0.55, green: 0.47, blue: 0.93), Color(red: 0.34, green: 0.26, blue: 0.74)]
        default: [Color(red: 0.33, green: 0.56, blue: 0.95), Color(red: 0.15, green: 0.33, blue: 0.75)]
        }
    }

    var body: some View {
        Text(category.title)
            .font(.headline)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: isWide ? 112 : 92, alignment: .bottomLeading)
            .background(alignment: .topTrailing) {
                Image(systemName: category.symbol)
                    .symbolVariant(.fill)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(height: 34) // symbols differ in height: their places don't
                    .padding(12)
                    .accessibilityHidden(true)
            }
            .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(.rect(cornerRadius: 18))
            .contentShape(.rect(cornerRadius: 18))
            .hoverEffect()
    }
}
