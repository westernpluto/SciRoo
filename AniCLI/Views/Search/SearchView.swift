import SwiftUI

/// What one source answered for the current search.
nonisolated enum SourceOutcome: Equatable, Sendable {
    case loading
    case loaded([Anime])
    case failed(ProviderError)
}

struct SearchView: View {
    @Environment(HistoryStore.self) private var history
    @State private var query = ""
    @State private var submittedQuery = ""
    @State private var outcomes: [Source: SourceOutcome] = [:]
    @State private var selection: Anime?
    @State private var searchTask: Task<Void, Never>?
    @AppStorage(Prefs.recentSearches) private var recentStorage = ""
    @AppStorage(Prefs.searchScope) private var scope = "all"
    @AppStorage(Prefs.preferredSource) private var preferredSource: Source = .hianime

    private var recents: [String] {
        recentStorage.split(separator: "\n").map(String.init)
    }

    /// The preferred source first; the scope bar can narrow it to one.
    private var visibleSources: [Source] {
        if let only = Source(rawValue: scope) { return [only] }
        return [preferredSource] + Source.allCases.filter { $0 != preferredSource }
    }

    var body: some View {
        // Outer display: one column. Inner display: results beside the selected show,
        // and the split view keeps both columns clear of the fold.
        NavigationSplitView {
            sidebar
                .navigationTitle("Search")
                .searchable(text: $query, prompt: "Anime title")
                .searchScopes($scope) {
                    Text("All").tag("all")
                    ForEach(Source.allCases) { source in
                        Text(source.name).tag(source.rawValue)
                    }
                }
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
                                       description: Text("Search \(Source.allCases.map(\.name).formatted()), then choose a title to see its episodes."))
            }
        }
    }

    @ViewBuilder
    private var sidebar: some View {
        if submittedQuery.isEmpty || outcomes.isEmpty {
            idleState
        } else if visibleSources.allSatisfy({ isEmptyResult(outcomes[$0]) }) {
            ContentUnavailableView.search(text: submittedQuery)
        } else if visibleSources.count == 1, let source = visibleSources.first,
                  case .failed(let error)? = outcomes[source] {
            ErrorStateView(error: error, source: source) { submit(submittedQuery) }
        } else {
            List(selection: $selection) {
                ForEach(visibleSources) { source in
                    Section {
                        switch outcomes[source] {
                        case .loading, nil:
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Searching \(source.name)…").foregroundStyle(.secondary)
                            }
                        case .failed(let error):
                            SourceErrorRow(source: source, error: error) { retry(source) }
                        case .loaded(let list) where list.isEmpty:
                            Text("No matches on \(source.name).")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        case .loaded(let list):
                            ForEach(list) { anime in
                                NavigationLink(value: anime) {
                                    AnimeRow(anime: anime, detail: historyDetail(for: anime))
                                }
                                .contextMenu {
                                    OpenInNewWindowButton(anime: anime)
                                }
                            }
                        }
                    } header: {
                        if visibleSources.count > 1 {
                            Text(source.name)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var idleState: some View {
        if recents.isEmpty {
            ContentUnavailableView("Search Anime", systemImage: "magnifyingglass",
                                   description: Text("Find a show by title on \(Source.allCases.map(\.name).formatted()), then pick an episode."))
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
    }

    private func isEmptyResult(_ outcome: SourceOutcome?) -> Bool {
        guard case .loaded(let list)? = outcome else { return false }
        return list.isEmpty
    }

    private func historyDetail(for anime: Anime) -> String? {
        guard let entry = history.entry(for: anime) else { return nil }
        return "Watched up to episode \(entry.lastEpisode) · \(entry.mode.label)"
    }

    /// Searches every source at once; each section fills in as its source answers.
    private func submit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        submittedQuery = trimmed
        remember(trimmed)
        searchTask?.cancel()
        outcomes = Dictionary(uniqueKeysWithValues: Source.allCases.map { ($0, SourceOutcome.loading) })
        searchTask = Task {
            await withTaskGroup(of: (Source, SourceOutcome).self) { group in
                for source in Source.allCases {
                    group.addTask { (source, await Self.outcome(of: trimmed, in: source)) }
                }
                for await (source, outcome) in group {
                    guard !Task.isCancelled else { return }
                    outcomes[source] = outcome
                }
            }
        }
    }

    private func retry(_ source: Source) {
        let text = submittedQuery
        guard !text.isEmpty else { return }
        outcomes[source] = .loading
        Task {
            let outcome = await Self.outcome(of: text, in: source)
            guard text == submittedQuery else { return }
            outcomes[source] = outcome
        }
    }

    @concurrent
    private static func outcome(of query: String, in source: Source) async -> SourceOutcome {
        do {
            return .loaded(try await Catalog.search(query, in: source))
        } catch {
            return .failed(ProviderError(error))
        }
    }

    private func remember(_ text: String) {
        var list = recents.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
        list.insert(text, at: 0)
        recentStorage = list.prefix(8).joined(separator: "\n")
    }
}
