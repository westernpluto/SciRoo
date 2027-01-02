import AVKit
import SwiftUI

#if os(iOS)
/// A button that opens a system menu. The menu's made when it opens and left alone after, so
/// nothing that happens to the episode redraws it while you read it; and the player hears when
/// it opens and closes, so the controls it hangs from stay up as long as it does. (SwiftUI's
/// `Menu` does neither: the controls hid from under it, and it flashed.)
struct PlayerMenuButton: UIViewRepresentable {
    let title: String
    let symbol: String
    var isEnabled = true
    let content: @MainActor () -> [MenuLine]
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
        var content: (@MainActor () -> [MenuLine])?
        var onOpen: (@MainActor (Bool) -> Void)?
        var symbol = ""
        private var isOpen = false

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                             configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            menu = UIMenu(children: elements)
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
            contextMenuInteraction?.updateVisibleMenu { visible in
                visible.identifier == self.menu?.identifier ? visible.replacingChildren(self.elements) : visible
            }
        }

        private var elements: [UIMenuElement] { (content?() ?? []).map(\.element) }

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

private extension MenuLine {
    /// As iOS's menus have it.
    var element: UIMenuElement {
        let image = symbol.flatMap { UIImage(systemName: $0) }
        switch kind {
        case .action(let isOn, let isEnabled, let staysOpen, let perform):
            var attributes: UIMenuElement.Attributes = []
            if !isEnabled { attributes.insert(.disabled) }
            if staysOpen { attributes.insert(.keepsMenuPresented) }
            return UIAction(title: title, image: image, attributes: attributes, state: isOn ? .on : .off) { action in
                perform()
                if staysOpen { (action.sender as? PlayerMenuButton.MenuButton)?.refreshMenu() }
            }
        case .submenu(let lines, let isOneOf):
            let menu = UIMenu(title: title, image: image, options: isOneOf ? .singleSelection : [], children: lines.map(\.element))
            menu.subtitle = subtitle
            return menu
        case .section(let lines, let isOneOf):
            return UIMenu(title: title, options: isOneOf ? [.displayInline, .singleSelection] : .displayInline, children: lines.map(\.element))
        }
    }
}
#endif

// MARK: - What the menus hold

/// A line of one of the player's menus, whichever system draws it.
struct MenuLine {
    enum Kind {
        /// `staysOpen`: the menu's still there after (where the system can).
        case action(isOn: Bool, isEnabled: Bool, staysOpen: Bool, perform: @MainActor () -> Void)
        /// `isOneOf`: one of them is always the one in use.
        case submenu([MenuLine], isOneOf: Bool)
        /// Between lines of its own, under its title if it has one.
        case section([MenuLine], isOneOf: Bool)
    }

    var title = ""
    var symbol: String?
    /// Small, under the title (a submenu's choice).
    var subtitle: String?
    let kind: Kind

    static func action(_ title: String, _ symbol: String? = nil, isOn: Bool = false, isEnabled: Bool = true, staysOpen: Bool = false,
                       perform: @escaping @MainActor () -> Void) -> MenuLine {
        MenuLine(title: title, symbol: symbol, kind: .action(isOn: isOn, isEnabled: isEnabled, staysOpen: staysOpen, perform: perform))
    }

    static func section(_ lines: [MenuLine], title: String = "", isOneOf: Bool = false) -> MenuLine {
        MenuLine(title: title, kind: .section(lines, isOneOf: isOneOf))
    }
}

/// The player's menus, as they are the moment they're opened.
@MainActor
enum PlayerMenus {
    /// A submenu of choices, the one in use beside its title.
    private static func choices<Value: Equatable>(_ title: String, _ symbol: String, _ values: [(label: String, value: Value)],
                                                  current: Value, pick: @escaping @MainActor (Value) -> Void) -> MenuLine {
        let lines = values.map { item in MenuLine.action(item.label, isOn: item.value == current) { pick(item.value) } }
        return MenuLine(title: title, symbol: symbol, subtitle: values.first { $0.value == current }?.label, kind: .submenu(lines, isOneOf: true))
    }

    static func options(_ model: PlayerModel) -> [MenuLine] {
        let qualities = [("Auto", 0)] + model.variants.filter { $0.height > 0 }.map { ($0.label, $0.height) }
        let playback = MenuLine.section([
            choices("Speed", "gauge.with.dots.needle.67percent", PlayerModel.speeds.map { (SpeedLabel.text($0), $0) },
                    current: model.speed) { model.setSpeed($0) },
            choices("Quality", "sparkles.tv", qualities.map { (label: $0.0, value: $0.1) }, current: model.quality) { model.setQuality($0) },
            choices("Audio", "waveform", AudioMode.allCases.map { ($0.label, $0) }, current: model.mode) { model.switchMode(to: $0) },
            source(model),
        ])

        let fills = MenuLine.action("Fill Screen", "arrow.up.left.and.arrow.down.right", isOn: model.videoFill) {
            withAnimation(.smooth) { model.videoFill.toggle() }
        }
        let timers: [(label: String, value: PlayerModel.SleepTimer)] = [("Off", .off)]
            + [15, 30, 45, 60].map { ("\($0) Minutes", .minutes($0)) } + [("End of Episode", .endOfEpisode)]
        var viewing = [choices("Sleep Timer", "moon.zzz", timers, current: model.sleep) { model.setSleep($0) }, fills]
        #if os(iOS) // (a Mac has no screen to touch by accident)
        if model.controlsOverlaid { viewing.append(.action("Lock Controls", "lock") { model.lock() }) }
        #endif

        let download: MenuLine = switch model.download?.state {
        case .finished?: .action("Downloaded", "checkmark.circle", isEnabled: false) {}
        case .downloading?, .queued?: .action("Downloading…", "arrow.down.circle", isEnabled: false) {}
        case let state: .action(state == .paused ? "Resume Download" : "Download Episode", "arrow.down.circle") { model.downloadEpisode() }
        }
        return [playback, .section(viewing), .section([download])]
    }

    /// Another source's copy of this episode, from where you are (missing subtitles…), and this
    /// one's stream: another server for it, or its link.
    private static func source(_ model: PlayerModel) -> MenuLine {
        let sources = choices("Source", "arrow.triangle.branch", model.sourceChoices.map { ($0.name, $0) },
                              current: model.currentSource) { model.switchSource(to: $0) }
        var stream: [MenuLine] = []
        if model.canSwitchServer {
            stream.append(.action("Try Another Server", "arrow.triangle.2.circlepath") { model.switchServer() })
        }
        if model.stream?.isOffline == false {
            // for reporting a problem with a stream: where it comes from, and what its host wants
            stream.append(.action("Copy Stream Link", "link") {
                Clipboard.copy(model.streamReport)
                model.flash("Stream link copied")
            })
        }
        guard !stream.isEmpty, case .submenu(let lines, _) = sources.kind else { return sources }
        return MenuLine(title: sources.title, symbol: sources.symbol, subtitle: sources.subtitle,
                        kind: .submenu([.section(lines, isOneOf: true), .section(stream)], isOneOf: false))
    }

    static func subtitles(_ model: PlayerModel) -> [MenuLine] {
        let off = MenuLine.action("Off", isOn: !model.subtitlesEnabled) { model.setSubtitlesEnabled(false) }
        var tracks = model.subtitleTracks.map { track in
            MenuLine.action(track.label, isOn: model.subtitlesEnabled && model.selectedSubtitle == track) {
                if model.selectedSubtitle != track { model.selectSubtitle(track) }
                model.setSubtitlesEnabled(true)
            }
        }
        if tracks.isEmpty { // the stream's own, which have no names
            tracks = [.action("On", isOn: model.subtitlesEnabled) { model.setSubtitlesEnabled(true) }]
        }
        var menu: [MenuLine] = [.section([off] + tracks, isOneOf: true)]

        let defaults = UserDefaults.standard
        let scale = defaults.object(forKey: Prefs.subtitleScale) as? Double ?? 1
        let sizes: [(label: String, value: Double)] = [("Small", 0.8), ("Standard", 1), ("Large", 1.2), ("Extra Large", 1.5)]
        let nearest = sizes.min { abs($0.value - scale) < abs($1.value - scale) }?.value ?? 1
        menu.append(.section([choices("Size", "textformat.size", sizes, current: nearest) { defaults.set($0, forKey: Prefs.subtitleScale) }]))

        // for a file that's off from its video: a quarter second a tap, the menu staying open
        if model.canTimeSubtitles {
            var timing: [MenuLine] = [
                .action("Show Earlier", "minus", staysOpen: true) { model.nudgeSubtitles(by: -SubtitleTiming.step) },
                .action("Show Later", "plus", staysOpen: true) { model.nudgeSubtitles(by: SubtitleTiming.step) },
            ]
            if model.subtitleDelay != 0 {
                timing.append(.action("Reset", "arrow.counterclockwise", staysOpen: true) { model.setSubtitleDelay(0) })
            }
            menu.append(.section(timing, title: "Timing: \(SubtitleTiming.describe(model.subtitleDelay))"))
        }
        return menu
    }
}

enum SpeedLabel {
    static func text(_ speed: Float) -> String { "\(Double(speed).formatted(.number.precision(.fractionLength(0...2))))×" }
}

// MARK: - AirPlay

#if os(iOS)
/// AirPlay, as one of the player's own buttons. iOS's picker is a view of its own that takes the
/// touch away as it opens, so a button drawn around it never heard the finger lift and stayed
/// pressed in: here it's out of sight, and opened by a button like the rest.
struct AirPlayButton: View {
    let model: PlayerModel
    @State private var picker = Picker()

    var body: some View {
        Button {
            model.holdControls() // iOS's list hangs from this button
            picker.open()
        } label: {
            Label("AirPlay", systemImage: "airplay.video")
                .foregroundStyle(model.isAirPlaying ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
        }
        .background { PickerHost(picker: picker).opacity(0.02).allowsHitTesting(false).accessibilityHidden(true) }
    }

    @MainActor
    final class Picker {
        let view = AVRoutePickerView()

        func open() {
            view.subviews.lazy.compactMap { $0 as? UIButton }.first?.sendActions(for: .touchUpInside)
        }
    }

    /// (it says when it opens but not always when it closes, so nothing waits on it)
    private struct PickerHost: UIViewRepresentable {
        let picker: Picker

        func makeUIView(context: Context) -> AVRoutePickerView {
            picker.view.prioritizesVideoDevices = true
            picker.view.accessibilityElementsHidden = true // the button's the one to find
            return picker.view
        }

        func updateUIView(_ view: AVRoutePickerView, context: Context) {}
    }
}
#endif
