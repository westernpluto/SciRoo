import SwiftUI

nonisolated enum AppTab: String, Hashable, Sendable {
    case home, browse, history, settings, search
}

/// System containers do the heavy lifting on iPhone Duo: on the outer display the tab bar and
/// navigation bars move to the side (vertical bars), and each tab's split view shows its list
/// and the chosen show side by side on the inner display, splitting 50/50 around the fold.
struct RootView: View {
    @SceneStorage("selectedTab") private var selectedTab: AppTab = .home

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                BrowseSplitView(placeholder: "Choose a show from the home page to see its episodes.") { navigator in
                    HomeView(navigator: navigator)
                }
            }
            Tab("Browse", systemImage: "square.grid.2x2", value: AppTab.browse) {
                BrowseSplitView(placeholder: "Choose a category, then a show.") { navigator in
                    BrowseView(navigator: navigator)
                }
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: AppTab.history) {
                HistoryView()
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                SettingsView()
            }
            Tab(value: AppTab.search, role: .search) {
                SearchView()
            }
        }
    }
}
