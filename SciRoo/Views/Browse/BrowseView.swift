import SwiftUI

/// Categories: hianime's listings (Most Popular, Top Airing, Movies …) and every genre.
/// Rows open their grid in the detail column (pushed on the folded outer display).
struct BrowseView: View {
    let navigator: BrowseNavigator
    @Environment(BrowseStore.self) private var store

    var body: some View {
        List {
            Section("Discover") {
                ForEach(BrowseCategory.discover) { row($0) }
            }
            Section("Format") {
                ForEach(BrowseCategory.formats) { row($0) }
            }
            Section("Audio") {
                ForEach(BrowseCategory.audio) { row($0) }
            }
            Section {
                ForEach(store.genres) { row($0) }
            } header: {
                Text("Genres")
            } footer: {
                Text("Listings come from HiAnime.")
            }
        }
        .navigationTitle("Browse")
        .task { await store.loadHome() } // the live genre list rides along with the home page
    }

    private func row(_ category: BrowseCategory) -> some View {
        CategoryRow(category: category, isSelected: navigator.selection == .category(category)) {
            navigator.open(category)
        }
    }
}

/// A button that looks like a navigation row. Buttons (not selection) so that, on the folded
/// display, tapping a row always opens it, even the one opened last time.
private struct CategoryRow: View {
    let category: BrowseCategory
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Label(category.title, systemImage: category.symbol)
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.15) : nil)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
