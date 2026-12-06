import SwiftUI

/// Categories: hianime's listings (Most Popular, Top Airing, Movies …) and every genre.
struct BrowseView: View {
    @Environment(BrowseStore.self) private var store

    var body: some View {
        List {
            Section("Discover") {
                ForEach(BrowseCategory.discover) { CategoryRow(category: $0) }
            }
            Section("Format") {
                ForEach(BrowseCategory.formats) { CategoryRow(category: $0) }
            }
            Section("Audio") {
                ForEach(BrowseCategory.audio) { CategoryRow(category: $0) }
            }
            Section {
                ForEach(store.genres) { CategoryRow(category: $0) }
            } header: {
                Text("Genres")
            } footer: {
                Text("Listings come from HiAnime.")
            }
        }
        .navigationTitle("Browse")
        .task { await store.loadHome() } // the live genre list rides along with the home page
    }
}

private struct CategoryRow: View {
    let category: BrowseCategory

    var body: some View {
        NavigationLink(value: category) {
            Label(category.title, systemImage: category.symbol)
        }
    }
}
