import SwiftUI

/// AniList's lists as a grid of quiet tiles, then its genres as chips. Two tiles across folded,
/// three unfolded.
struct BrowseView: View {
    @Environment(BrowseStore.self) private var store
    @Environment(\.isWideLayout) private var isWide

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(title: "Discover")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: isWide ? 3 : 2), spacing: 10) {
                        ForEach(BrowseCategory.discover) { category in
                            NavigationLink(value: BrowseRoute.category(category)) {
                                CategoryTile(category: category)
                            }
                            .buttonStyle(.plain)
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

private struct CategoryTile: View {
    let category: BrowseCategory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: category.symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(height: 24, alignment: .leading) // symbols differ in height: the tiles don't
            Text(category.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.fill.quaternary, in: .rect(cornerRadius: 16, style: .continuous))
        .contentShape(.rect(cornerRadius: 16))
        .hoverEffect()
    }
}
