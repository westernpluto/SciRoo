import SwiftUI

struct SearchView: View {
    @Environment(HistoryStore.self) private var history
    @State private var query = ""
    @State private var submittedQuery = ""
    @State private var results: [Anime] = []
    @State private var phase: LoadPhase = .idle
    @State private var selection: Anime?
    @State private var searchTask: Task<Void, Never>?
    @AppStorage(Prefs.recentSearches) private var recentStorage = ""

    private var recents: [String] {
        recentStorage.split(separator: "\n").map(String.init)
    }

    var body: some View {
        // Outer display: one column. Inner display: results beside the selected show,
        // and the split view keeps both columns clear of the fold.
        NavigationSplitView {
            sidebar
                .navigationTitle("Search")
                .searchable(text: $query, prompt: "Anime title")
                .searchSuggestions {
                    if query.isEmpty {
                        ForEach(recents, id: \.self) { recent in
                            Label(recent, systemImage: "clock.arrow.circlepath")
                                .searchCompletion(recent)
                        }
                    }
                }
                .onSubmit(of: .search) { submit(query) }
        } detail: {
            if let selection {
                AnimeDetailView(anime: selection)
                    .id(selection.id)
            } else {
                ContentUnavailableView("Pick a Show", systemImage: "play.rectangle.on.rectangle",
                                       description: Text("Search hianime, then choose a title to see its episodes."))
            }
        }
    }

    @ViewBuilder
    private var sidebar: some View {
        switch phase {
        case .idle:
            if recents.isEmpty {
                ContentUnavailableView("Search Anime", systemImage: "magnifyingglass",
                                       description: Text("Find a show by title, then pick an episode."))
            } else {
                List {
                    Section("Recent Searches") {
                        ForEach(recents, id: \.self) { recent in
                            Button {
                                query = recent
                                submit(recent)
                            } label: {
                                Label(recent, systemImage: "clock.arrow.circlepath")
                            }
                            .foregroundStyle(.primary)
                        }
                        .onDelete { offsets in
                            var list = recents
                            list.remove(atOffsets: offsets)
                            recentStorage = list.joined(separator: "\n")
                        }
                    }
                }
            }
        case .loading:
            ProgressView("Searching…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ErrorStateView(error: error) { submit(submittedQuery) }
        case .loaded:
            if results.isEmpty {
                ContentUnavailableView.search(text: submittedQuery)
            } else {
                List(results, selection: $selection) { anime in
                    NavigationLink(value: anime) {
                        AnimeRow(anime: anime, detail: historyDetail(for: anime))
                    }
                    .contextMenu {
                        OpenInNewWindowButton(anime: anime)
                    }
                }
            }
        }
    }

    private func historyDetail(for anime: Anime) -> String? {
        guard let entry = history.entry(for: anime) else { return nil }
        return "Watched up to episode \(entry.lastEpisode) · \(entry.mode.label)"
    }

    private func submit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        submittedQuery = trimmed
        remember(trimmed)
        searchTask?.cancel()
        phase = .loading
        searchTask = Task {
            do {
                let found = try await HiAnime.shared.search(trimmed)
                guard !Task.isCancelled else { return }
                results = found
                phase = .loaded
            } catch is CancellationError {
                // superseded by a newer search
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(ProviderError(error))
            }
        }
    }

    private func remember(_ text: String) {
        var list = recents.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
        list.insert(text, at: 0)
        recentStorage = list.prefix(8).joined(separator: "\n")
    }
}
