#if os(macOS)
import AVKit
import SwiftUI

// What the player has on a Mac that it hasn't on an iPhone: a pointer, a window with buttons of its
// own, a full screen, and a volume.

/// The window the player's in.
@MainActor
enum PlayerWindow {
    private static var window: NSWindow? { NSApp.keyWindow ?? NSApp.mainWindow }
    static var isFullScreen: Bool { window?.styleMask.contains(.fullScreen) == true }
    /// The player made it so, so it's put back when the player's closed.
    private static var wentFullScreen = false

    static func toggleFullScreen() {
        guard let window else { return }
        wentFullScreen = !isFullScreen
        window.toggleFullScreen(nil)
    }

    /// Esc goes back a step at a time: from the episodes, from the full screen, from the player.
    static func stepBack(_ model: PlayerModel, close: () -> Void) {
        if model.showsSidebar {
            model.showsSidebar = false
        } else if isFullScreen {
            toggleFullScreen()
        } else {
            close()
        }
    }

    static func leaveFullScreen() {
        if wentFullScreen, isFullScreen { window?.toggleFullScreen(nil) }
        wentFullScreen = false
    }
}

/// The controls come with the pointer and go when it rests; with them go the pointer itself and the
/// window's three buttons, so there's only the picture.
struct PointerAndWindow: ViewModifier {
    let model: PlayerModel
    let close: () -> Void

    func body(content: Content) -> some View {
        content.background { Frame(model: model, close: close, isBare: !model.controlsVisible && !model.isFailed) }
    }
}

/// Behind all of the player: it's told where the pointer goes whatever that's over (SwiftUI tells
/// what's under it, and then not past a view of AppKit's own, as what takes the clicks is).
private struct Frame: NSViewRepresentable {
    let model: PlayerModel
    let close: () -> Void
    /// Only the picture.
    let isBare: Bool

    func makeNSView(context: Context) -> Holder { Holder(model: model) }

    func updateNSView(_ view: Holder, context: Context) {
        view.model = model
        view.close = close
        view.isShown = !isBare
    }

    static func dismantleNSView(_ view: Holder, coordinator: ()) { view.restore() }

    final class Holder: NSView {
        var model: PlayerModel
        var isShown = true {
            didSet {
                guard isShown != oldValue else { return }
                show(isShown)
                if !isShown, isInside { NSCursor.setHiddenUntilMouseMoves(true) }
            }
        }
        private weak var buttons: NSView?
        /// The window it was in (it may be out of it by the time it's taken down).
        private weak var home: NSWindow?
        private var isInside = false
        private var last = CGPoint(x: -1, y: -1)
        var close: () -> Void = {}
        /// Esc, which AppKit takes for itself before the menu bar could have it; and the pointer, which
        /// it keeps from a view that has glass over it.
        private var feeds: [Any?] = []

        init(model: PlayerModel) {
            self.model = model
            super.init(frame: .zero)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { moved() }

        override func mouseExited(with event: NSEvent) {
            // (said, too, as the controls come up under it: only if it's really gone)
            guard let window, !NSRect(origin: .zero, size: window.frame.size).contains(window.mouseLocationOutsideOfEventStream) else { return }
            isInside = false
            model.pointerLeft()
        }

        private func moved() {
            guard let window else { return }
            isInside = true
            let point = window.mouseLocationOutsideOfEventStream
            guard abs(point.x - last.x) + abs(point.y - last.y) > 1 else { return }
            last = point
            model.pointerMoved()
        }

        /// The window's bar as the page had it.
        private var bar: (hasToolbar: Bool, isClear: Bool, title: NSWindow.TitleVisibility)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, bar == nil else { return }
            window.acceptsMouseMovedEvents = true
            window.makeFirstResponder(nil) // (the keys are the player's, not the search field's)
            PointerCenter.shared.cover(window, true)
            feeds.append(NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                if let self, event.window === self.window { self.moved() }
                return event
            })
            feeds.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.keyCode == 53, event.window === self.window, self.window?.attachedSheet == nil else { return event }
                PlayerWindow.stepBack(self.model, close: self.close)
                return nil
            })
            home = window
            buttons = window.standardWindowButton(.closeButton)?.superview
            bar = (window.toolbar?.isVisible ?? false, window.titlebarAppearsTransparent, window.titleVisibility)
            // the page's toolbar goes, and only that: SwiftUI's way of hiding it takes the three
            // buttons along
            window.toolbar?.isVisible = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            show(isShown)
        }

        /// The player's going: the page has its bar back.
        func restore() {
            for case let feed? in feeds { NSEvent.removeMonitor(feed) }
            feeds = []
            show(true)
            guard let window = window ?? home, let bar else { return }
            PointerCenter.shared.cover(window, false)
            window.toolbar?.isVisible = bar.hasToolbar
            window.titlebarAppearsTransparent = bar.isClear
            window.titleVisibility = bar.title
            self.bar = nil
        }

        func show(_ shows: Bool) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                buttons?.animator().alphaValue = shows ? 1 : 0
            }
        }
    }
}

/// A click on the picture plays or pauses; two fill the screen with it, or the window again. (Not a
/// view of AppKit's own: one of those takes the clicks of the buttons drawn over it.)
struct PictureClicks: View {
    let model: PlayerModel

    var body: some View {
        Color.clear
            .contentShape(.rect)
            .onTapGesture {
                guard !model.isFailed else { return }
                model.toggleByHand()
                // (the first of two did that already: undone by the second)
                if NSApp.currentEvent?.clickCount == 2 { PlayerWindow.toggleFullScreen() }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Menus

/// A button that opens one of the player's menus. It's made as it opens, and the player hears when
/// it opens and closes, so the controls it hangs from stay up as long as it does.
struct PlayerMenuButton: View {
    let title: String
    let symbol: String
    var isEnabled = true
    let content: @MainActor () -> [MenuLine]
    let onOpen: @MainActor (Bool) -> Void
    @State private var anchor = Anchor()

    var body: some View {
        Button(action: open) { Label(title, systemImage: symbol) }
            .buttonStyle(IconButtonStyle())
            .disabled(!isEnabled)
            .help(title)
            .background { Place(anchor: anchor).allowsHitTesting(false) }
    }

    private func open() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)
        content().enumerated().forEach { $1.add(to: menu, isFirst: $0 == 0) }
        onOpen(true)
        // above the button, its right edge on the button's: that's where there's room. (It waits here
        // until it's closed.)
        menu.popUp(positioning: nil, at: NSPoint(x: anchor.view.bounds.width - menu.size.width, y: -menu.size.height - 8), in: anchor.view)
        onOpen(false)
    }

    private final class Anchor {
        let view: NSView = FlippedView()
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    private struct Place: NSViewRepresentable {
        let anchor: Anchor
        func makeNSView(context: Context) -> NSView { anchor.view }
        func updateNSView(_ view: NSView, context: Context) {}
    }
}

private extension MenuLine {
    func add(to menu: NSMenu, isFirst: Bool) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        switch kind {
        case .action(let isOn, let isEnabled, _, let perform):
            let target = Target(perform)
            item.target = target
            item.representedObject = target // (the item only holds its target weakly)
            item.action = #selector(Target.chosen)
            item.state = isOn ? .on : .off
            item.isEnabled = isEnabled
            menu.addItem(item)
        case .submenu(let lines, _):
            let inner = NSMenu()
            inner.autoenablesItems = false
            lines.enumerated().forEach { $1.add(to: inner, isFirst: $0 == 0) }
            item.submenu = inner
            if let subtitle { item.badge = NSMenuItemBadge(string: subtitle) }
            menu.addItem(item)
        case .section(let lines, _):
            if !isFirst { menu.addItem(.separator()) }
            if !title.isEmpty { menu.addItem(.sectionHeader(title: title)) }
            for line in lines { line.add(to: menu, isFirst: true) }
        }
    }

    final class Target: NSObject {
        let perform: @MainActor () -> Void
        init(_ perform: @escaping @MainActor () -> Void) { self.perform = perform }
        @objc func chosen() { perform() }
    }
}

// MARK: - AirPlay

/// The Mac's own list of screens to send the picture to, as one of the player's buttons.
struct AirPlayButton: View {
    let model: PlayerModel

    var body: some View {
        Picker(player: model.player)
            .frame(width: 17, height: 17)
            .frame(width: 30, height: 30)
            .help("AirPlay")
    }

    private struct Picker: NSViewRepresentable {
        let player: AVPlayer

        func makeNSView(context: Context) -> AVRoutePickerView {
            let view = AVRoutePickerView()
            view.isRoutePickerButtonBordered = false
            view.setRoutePickerButtonColor(.white, for: .normal)
            view.setRoutePickerButtonColor(.white.withAlphaComponent(0.6), for: .normalHighlighted)
            view.setRoutePickerButtonColor(.controlAccentColor, for: .active)
            view.player = player
            return view
        }

        func updateNSView(_ view: AVRoutePickerView, context: Context) {
            if view.player !== player { view.player = player }
        }
    }
}
#endif
