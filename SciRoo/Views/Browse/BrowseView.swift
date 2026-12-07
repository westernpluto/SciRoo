import SwiftUI

/// Categories as a grid of quiet tiles, then every genre as chips. The grid uses the width it
/// gets: two tiles across folded, four unfolded.
struct BrowseView: View {
    @Environment(BrowseStore.self) private var store
    @Environment(\.isWideLayout) private var isWide

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                tiles("Discover", BrowseCategory.discover)
                tiles("Format", BrowseCategory.formats + BrowseCategory.audio)
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(title: "Genres")
                    GenreChips(genres: store.genres)
                        .padding(.horizontal, 20)
                }
            }
            .padding(.vertical, 8)
        }
        .navigationTitle("Browse")
        .task { await store.loadHome() } // the live genre list rides along with the home page
    }

    private func tiles(_ title: String, _ categories: [BrowseCategory]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: title)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: isWide ? 4 : 2), spacing: 10) {
                ForEach(categories) { category in
                    NavigationLink(value: BrowseRoute.category(category)) {
                        CategoryTile(category: category)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }
}

private struct CategoryTile: View {
    let category: BrowseCategory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: category.symbol)
                .font(.title3)
                .foregroundStyle(.tint)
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
