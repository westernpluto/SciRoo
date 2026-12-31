import AVKit
import SwiftUI
import UIKit

/// A button that opens a system menu. The menu's made when it opens and left alone after, so
/// nothing that happens to the episode redraws it while you read it; and the player hears when
/// it opens and closes, so the controls it hangs from stay up as long as it does. (SwiftUI's
/// `Menu` does neither: the controls hid from under it, and it flashed.)
struct PlayerMenuButton: UIViewRepresentable {
    let title: String
    let symbol: String
    var isEnabled = true
    let content: @MainActor () -> [UIMenuElement]
    let onOpen: @MainActor (Bool) -> Void

    func makeUIView(context: Context) -> MenuButton {
        let button = MenuButton(type: .system)
        button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        button.tintColor = .white
        button.menu = UIMenu() // (without one, a tap wouldn't ask for it)
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }

    func updateUIView(_ button: MenuButton, context: Context) {
        button.content = content
        button.onOpen = onOpen
        if button.symbol != symbol {
            button.symbol = symbol
            button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)), for: .normal)
        }
        if button.accessibilityLabel != title { button.accessibilityLabel = title }
        if button.isEnabled != isEnabled { button.isEnabled = isEnabled }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MenuButton, context: Context) -> CGSize? {
        CGSize(width: PlayerMetrics.button, height: PlayerMetrics.button)
    }

    static func dismantleUIView(_ button: MenuButton, coordinator: ()) { button.wentAway() }

    final class MenuButton: UIButton {
        var content: (@MainActor () -> [UIMenuElement])?
        var onOpen: (@MainActor (Bool) -> Void)?
        var symbol = ""
        private var isOpen = false

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                             configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            menu = UIMenu(children: content?() ?? [])
            return super.contextMenuInteraction(interaction, configurationForMenuAtLocation: location)
        }

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                             animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
            isOpen = true
            onOpen?(true)
        }

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
                                             animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
            wentAway()
        }

        func wentAway() {
            guard isOpen else { return }
            isOpen = false
            onOpen?(false)
        }

        /// An item that stays open changed something the menu shows.
        func refreshMenu() {
            contextMenuInteraction?.updateVisibleMenu { [content] visible in
                visible.identifier == self.menu?.identifier ? visible.replacingChildren(content?() ?? []) : visible
            }
        }

        override var isHighlighted: Bool {
            didSet {
                guard isHighlighted != oldValue else { return }
                UIView.animate(springDuration: 0.25, bounce: 0.2) {
                    self.imageView?.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.86, y: 0.86) : .identity
                }
            }
        }
    }
}

// MARK: - What the menus hold

/// The player's menus, as they are the moment they're opened.
@MainActor
enum PlayerMenus {
    /// A submenu of choices, the one in use beside its title.
    private static func choices<Value: Equatable>(_ title: String, _ symbol: String, _ values: [(label: String, value: Value)],
                                                  current: Value, pick: @escaping @MainActor (Value) -> Void) -> UIMenu {
        let actions = values.map { item in
            UIAction(title: item.label, state: item.value == current ? .on : .off) { _ in pick(item.value) }
        }
        let menu = UIMenu(title: title, image: UIImage(systemName: symbol), options: .singleSelection, children: actions)
        menu.subtitle = values.first { $0.value == current }?.label
        return menu
    }

    private static func section(_ children: [UIMenuElement], title: String = "") -> UIMenu {
        UIMenu(title: title, options: .displayInline, children: children)
    }

    static func options(_ model: PlayerModel) -> [UIMenuElement] {
        let qualities = [("Auto", 0)] + model.variants.filter { $0.height > 0 }.map { ($0.label, $0.height) }
        let playback = section([
            choices("Speed", "gauge.with.dots.needle.67percent", PlayerModel.speeds.map { (SpeedLabel.text($0), $0) },
                    current: model.speed) { model.setSpeed($0) },
            choices("Quality", "sparkles.tv", qualities.map { (label: $0.0, value: $0.1) }, current: model.quality) { model.setQuality($0) },
            choices("Audio", "waveform", AudioMode.allCases.map { ($0.label, $0) }, current: model.mode) { model.switchMode(to: $0) },
            source(model),
        ])

        let fills = UIAction(title: "Fill Screen", image: UIImage(systemName: "arrow.up.left.and.arrow.down.right"),
                             state: model.videoFill ? .on : .off) { _ in
            withAnimation(.smooth) { model.videoFill.toggle() }
        }
        let timers: [(label: String, value: PlayerModel.SleepTimer)] = [("Off", .off)]
            + [15, 30, 45, 60].map { ("\($0) Minutes", .minutes($0)) } + [("End of Episode", .endOfEpisode)]
        var viewing: [UIMenuElement] = [choices("Sleep Timer", "moon.zzz", timers, current: model.sleep) { model.setSleep($0) }, fills]
        if model.controlsOverlaid {
            viewing.append(UIAction(title: "Lock Controls", image: UIImage(systemName: "lock")) { _ in model.lock() })
        }

        let download = switch model.download?.state {
        case .finished?:
            UIAction(title: "Downloaded", image: UIImage(systemName: "checkmark.circle"), attributes: .disabled) { _ in }
        case .downloading?, .queued?:
            UIAction(title: "Downloading…", image: UIImage(systemName: "arrow.down.circle"), attributes: .disabled) { _ in }
        case let state:
            UIAction(title: state == .paused ? "Resume Download" : "Download Episode",
                     image: UIImage(systemName: "arrow.down.circle")) { _ in model.downloadEpisode() }
        }
        return [playback, section(viewing), section([download])]
    }

    /// Another source's copy of this episode, from where you are (missing subtitles…), and this
    /// one's stream: another server for it, or its link.
    private static func source(_ model: PlayerModel) -> UIMenu {
        let sources = choices("Source", "arrow.triangle.branch", model.sourceChoices.map { ($0.name, $0) },
                              current: model.currentSource) { model.switchSource(to: $0) }
        var stream: [UIMenuElement] = []
        if model.canSwitchServer {
            stream.append(UIAction(title: "Try Another Server", image: UIImage(systemName: "arrow.triangle.2.circlepath")) { _ in
                model.switchServer()
            })
        }
        if model.stream?.isOffline == false {
            // for reporting a problem with a stream: where it comes from, and what its host wants
            stream.append(UIAction(title: "Copy Stream Link", image: UIImage(systemName: "link")) { _ in
                UIPasteboard.general.string = model.streamReport
                model.flash("Stream link copied")
            })
        }
        guard !stream.isEmpty else { return sources }
        let menu = UIMenu(title: sources.title, image: sources.image, children: [
            UIMenu(options: [.displayInline, .singleSelection], children: sources.children), section(stream),
        ])
        menu.subtitle = sources.subtitle
        return menu
    }

    static func subtitles(_ model: PlayerModel) -> [UIMenuElement] {
        let off = UIAction(title: "Off", state: model.subtitlesEnabled ? .off : .on) { _ in model.setSubtitlesEnabled(false) }
        var tracks: [UIMenuElement] = model.subtitleTracks.map { track in
            UIAction(title: track.label, state: model.subtitlesEnabled && model.selectedSubtitle == track ? .on : .off) { _ in
                if model.selectedSubtitle != track { model.selectSubtitle(track) }
                model.setSubtitlesEnabled(true)
            }
        }
        if tracks.isEmpty { // the stream's own, which have no names
            tracks = [UIAction(title: "On", state: model.subtitlesEnabled ? .on : .off) { _ in model.setSubtitlesEnabled(true) }]
        }
        var menu: [UIMenuElement] = [UIMenu(options: [.displayInline, .singleSelection], children: [off] + tracks)]

        let defaults = UserDefaults.standard
        let scale = defaults.object(forKey: Prefs.subtitleScale) as? Double ?? 1
        let sizes: [(label: String, value: Double)] = [("Small", 0.8), ("Standard", 1), ("Large", 1.2), ("Extra Large", 1.5)]
        let nearest = sizes.min { abs($0.value - scale) < abs($1.value - scale) }?.value ?? 1
        menu.append(section([choices("Size", "textformat.size", sizes, current: nearest) { defaults.set($0, forKey: Prefs.subtitleScale) }]))

        // for a file that's off from its video: a quarter second a tap, the menu staying open
        if model.canTimeSubtitles {
            func nudge(_ title: String, _ symbol: String, _ change: @escaping @MainActor () -> Void) -> UIAction {
                UIAction(title: title, image: UIImage(systemName: symbol), attributes: .keepsMenuPresented) { action in
                    change()
                    (action.sender as? PlayerMenuButton.MenuButton)?.refreshMenu()
                }
            }
            var timing = [nudge("Show Earlier", "minus") { model.nudgeSubtitles(by: -SubtitleTiming.step) },
                          nudge("Show Later", "plus") { model.nudgeSubtitles(by: SubtitleTiming.step) }]
            if model.subtitleDelay != 0 {
                timing.append(nudge("Reset", "arrow.counterclockwise") { model.setSubtitleDelay(0) })
            }
            menu.append(section(timing, title: "Timing: \(SubtitleTiming.describe(model.subtitleDelay))"))
        }
        return menu
    }
}

enum SpeedLabel {
    static func text(_ speed: Float) -> String { "\(Double(speed).formatted(.number.precision(.fractionLength(0...2))))×" }
}

// MARK: - AirPlay

/// AirPlay, as one of the player's own buttons. iOS's picker is a view of its own that takes the
/// touch away as it opens, so a button drawn around it never heard the finger lift and stayed
/// pressed in: here it's out of sight, and opened by a button like the rest.
struct AirPlayButton: View {
    let model: PlayerModel
    @State private var picker = Picker()

    var body: some View {
        Button { picker.open() } label: {
            Label("AirPlay", systemImage: "airplay.video")
                .foregroundStyle(model.isAirPlaying ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
        }
        .background { PickerHost(picker: picker, onOpen: { model.menuOpened($0) }).opacity(0.02).allowsHitTesting(false).accessibilityHidden(true) }
    }

    @MainActor
    final class Picker {
        let view = AVRoutePickerView()

        func open() {
            view.subviews.lazy.compactMap { $0 as? UIButton }.first?.sendActions(for: .touchUpInside)
        }
    }

    private struct PickerHost: UIViewRepresentable {
        let picker: Picker
        let onOpen: @MainActor (Bool) -> Void

        func makeCoordinator() -> Delegate { Delegate() }

        func makeUIView(context: Context) -> AVRoutePickerView {
            picker.view.prioritizesVideoDevices = true
            picker.view.accessibilityElementsHidden = true // the button's the one to find
            picker.view.delegate = context.coordinator
            return picker.view
        }

        func updateUIView(_ view: AVRoutePickerView, context: Context) { context.coordinator.onOpen = onOpen }
    }

    final class Delegate: NSObject, AVRoutePickerViewDelegate {
        var onOpen: (@MainActor (Bool) -> Void)?
        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) { onOpen?(true) }
        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) { onOpen?(false) }
    }
}
