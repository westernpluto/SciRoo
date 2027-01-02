#if os(iOS)
import SwiftUI

nonisolated enum AppTab: String, Hashable, Sendable {
    case home, browse, schedule, history, search
}

/// One navigation stack per tab, each told how the screen lies (see `ScreenShape`): closed, a
/// phone-sized column; open, two pages facing each other at the hinge; open and upright, one wide
/// column. The system has the tab and navigation bars down the side but for the last.
struct RootView: View {
    @SceneStorage("selectedTab") private var selectedTab: AppTab = .home

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                stack { HomeView() }
            }
            Tab("Browse", systemImage: "square.grid.2x2", value: AppTab.browse) {
                stack { BrowseView() }
            }
            Tab("Schedule", systemImage: "calendar", value: AppTab.schedule) {
                stack { ScheduleView() }
            }
            Tab("Library", systemImage: "rectangle.stack", value: AppTab.history) {
                stack { LibraryView() }
            }
            Tab(value: AppTab.search, role: .search) {
                stack { SearchView() }
            }
        }
        .hostsPlayer()
        .onAppear {
            LaunchClock.markFirstScreen()
            // UI tests start where they ask to, not on the tab the last run left open
            if UITesting.isActive { selectedTab = UITesting.searchQuery != nil ? .search : .home }
        }
    }

    private func stack<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            content()
                .modifier(SettingsButton())
                .browseDestinations()
        }
        .measuresScreen()
    }
}

/// Settings, in the same corner of every tab.
private struct SettingsButton: ViewModifier {
    @State private var showsSettings = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { showsSettings = true }
                        .accessibilityIdentifier("settings.open")
                }
            }
            .sheet(isPresented: $showsSettings) { SettingsView() }
    }
}
#endif
