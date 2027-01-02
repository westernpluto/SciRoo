import SwiftUI

/// A show from the schedule (or a season chart), found on the sources (in history first, then
/// by its titles, else by its MAL id from its episode guide), then its page.
struct ListingDestination: View {
    let entry: ShowInfo.Entry
    @Environment(HistoryStore.self) private var history
    @State private var found: Anime?
    @State private var searched = false

    var body: some View {
        Group {
            if let found {
                AnimeDetailView(anime: found)
            } else if searched {
                ContentUnavailableView("Not Found", systemImage: "magnifyingglass",
                                       description: Text("No source lists \(entry.title) yet."))
                    .navigationTitle(entry.title)
                    .accessibilityIdentifier("listing.notfound")
            } else {
                // the show's poster (the one just tapped) while it's found on the sources
                VStack(spacing: 20) {
                    PosterImage(anime: Anime(id: "anilist:\(entry.anilistID)", title: entry.title, malID: entry.malID,
                                             poster: entry.cover, altTitles: entry.altTitles), cornerRadius: 14)
                        .frame(width: 150, height: 225)
                        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                    ProgressView()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(entry.title)
                .navigationBarTitleDisplayMode(.inline)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Finding \(entry.title)")
                .accessibilityIdentifier("listing.finding")
            }
        }
        .task {
            guard found == nil else { return }
            // its page's info and art meanwhile, so the page opens whole
            if let malID = entry.malID { Task { await Catalog.warmSeason(malID: malID) } }
            if var show = await SeasonFinder.find(entry, in: history) {
                if show.poster == nil { show.poster = entry.cover }
                found = show
            }
            searched = true
        }
    }
}
