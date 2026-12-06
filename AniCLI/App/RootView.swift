import SwiftUI

nonisolated enum AppTab: String, Hashable, Sendable {
    case history, settings, search
}

/// System containers do the heavy lifting on iPhone Duo: on the outer display the tab bar and
/// navigation bars move to the side (vertical bars), and each tab's NavigationSplitView shows
/// list + detail side by side on the inner display, splitting 50/50 around the fold.
struct RootView: View {
    @SceneStorage("selectedTab") private var selectedTab: AppTab = .search

    var body: some View {
        TabView(selection: $selectedTab) {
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
