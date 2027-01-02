#if os(macOS)
import AppKit
import SwiftUI

/// The Mac app's own beginnings and end.
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        // ready for downloads and streams that play through it
        Task { _ = await LocalStreamServer.shared.start() }
        _ = DownloadStore.shared // (downloads left unfinished carry on)
    }

    /// With its window closed SciRoo's done, unless it's still downloading.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !DownloadStore.shared.items.values.contains { $0.state == .downloading || $0.state == .queued }
    }
}

// MARK: - The menu bar

extension FocusedValues {
    /// The player in the window in front, if there's one.
    @Entry var player: PlayerModel?
    @Entry var playerClose: PlayerClose?
    /// Where the window in front is, and its search field.
    @Entry var place: Binding<MacPlace>?
    @Entry var findAction: MenuAction?
    @Entry var reload: MenuAction?
}

/// (a name for what closes the player, so the menu can be given it)
final class PlayerClose {
    let perform: @MainActor () -> Void
    init(_ perform: @escaping @MainActor () -> Void) { self.perform = perform }
}

/// (a name for something a window does, for the menu to be given it)
final class MenuAction {
    let perform: @MainActor () -> Void
    init(_ perform: @escaping @MainActor () -> Void) { self.perform = perform }
}

/// Playback, and where to go. Everything the player does has a key, and is listed here with it.
struct SciRooCommands: Commands {
    var body: some Commands {
        CommandGroup(before: .sidebar) { ReloadItem() }
        CommandMenu("Go") { GoMenu() }
        CommandMenu("Playback") { PlaybackMenu() }
    }
}

private struct ReloadItem: View {
    @FocusedValue(\.reload) private var reload
    @FocusedValue(\.player) private var player

    var body: some View {
        Button("Reload") { reload?.perform() }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(reload == nil || player != nil)
        Divider()
    }
}

private struct GoMenu: View {
    @FocusedValue(\.place) private var place
    @FocusedValue(\.findAction) private var find
    @FocusedValue(\.player) private var player

    private static let places: [(name: String, place: MacPlace)] = [("Home", .home), ("Schedule", .schedule)]
        + BrowseCategory.discover.prefix(2).map { ($0.title, .list($0.path)) } + [("History", .history), ("Downloads", .downloads)]

    var body: some View {
        Group {
            ForEach(Array(Self.places.enumerated()), id: \.element.name) { index, item in
                Button(item.name) { place?.wrappedValue = item.place }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Divider()
            Button("Search…") { find?.perform() }
                .keyboardShortcut("f", modifiers: .command)
        }
        .disabled(place == nil || player != nil)
    }
}

private struct PlaybackMenu: View {
    @FocusedValue(\.player) private var player
    @FocusedValue(\.playerClose) private var close

    var body: some View {
        Group {
            Button(player?.isPlaying == true ? "Pause" : "Play") { player?.toggleByHand() }
                .keyboardShortcut(.space, modifiers: [])
            Button("Back 10 Seconds") { player?.keySkip(by: -10) }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button("Forward 10 Seconds") { player?.keySkip(by: 10) }
                .keyboardShortcut(.rightArrow, modifiers: [])
            Button(player?.activeSkip?.label ?? "Skip Opening") { player?.performSkip() }
                .keyboardShortcut("s", modifiers: [])
                .disabled(player?.activeSkip == nil)
            Divider()
            Button("Previous Episode") { player?.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(player?.hasPrevious != true)
            Button("Next Episode") { player?.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(player?.hasNext != true)
            Button(player?.showsSidebar == true ? "Hide Episodes" : "Show Episodes") { player?.toggleEpisodes() }
                .keyboardShortcut("e", modifiers: [])
                .disabled((player?.episodes.count ?? 0) < 2)
        }
        .disabled(player == nil)
        Divider()
        Group {
            Button("Volume Up") { player?.changeVolume(by: 0.1) }
                .keyboardShortcut(.upArrow, modifiers: [])
            Button("Volume Down") { player?.changeVolume(by: -0.1) }
                .keyboardShortcut(.downArrow, modifiers: [])
            Button(player?.isMuted == true ? "Unmute" : "Mute") { player?.toggleMute() }
                .keyboardShortcut("m", modifiers: [])
            Picker("Speed", selection: Binding(get: { player?.speed ?? 1 }, set: { player?.setSpeed($0) })) {
                ForEach(PlayerModel.speeds, id: \.self) { Text(SpeedLabel.text($0)).tag($0) }
            }
        }
        .disabled(player == nil)
        Divider()
        Group {
            Button(player?.subtitlesEnabled == true ? "Hide Subtitles" : "Show Subtitles") {
                if let player { player.setSubtitlesEnabled(!player.subtitlesEnabled) }
            }
            .keyboardShortcut("c", modifiers: [])
            .disabled(player?.hasSubtitles != true)
            Button("Show Subtitles Earlier") { player?.nudgeSubtitles(by: -SubtitleTiming.step) }
                .keyboardShortcut("z", modifiers: [])
                .disabled(player?.hasSubtitles != true || player?.canTimeSubtitles != true)
            Button("Show Subtitles Later") { player?.nudgeSubtitles(by: SubtitleTiming.step) }
                .keyboardShortcut("x", modifiers: [])
                .disabled(player?.hasSubtitles != true || player?.canTimeSubtitles != true)
        }
        .disabled(player == nil)
        Divider()
        Group {
            Button("Full Screen") { PlayerWindow.toggleFullScreen() }
                .keyboardShortcut("f", modifiers: [])
            Button("Fill Window") { withAnimation(.smooth) { player?.videoFill.toggle() } }
                .keyboardShortcut("a", modifiers: [])
            Button("Picture in Picture") { player?.togglePictureInPicture() }
                .keyboardShortcut("p", modifiers: [])
                .disabled(player?.canUsePictureInPicture != true)
            Button("Close Player") { close?.perform() }
                .keyboardShortcut(.escape, modifiers: [])
        }
        .disabled(player == nil)
    }
}
#endif
