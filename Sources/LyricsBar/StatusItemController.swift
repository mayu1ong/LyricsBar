import AppKit
import SwiftUI
import LyricsCore

/// Transparent overlay that reports the pointer entering/leaving the status item. A tracking area
/// added straight to the NSStatusBarButton with the controller as owner never fired; a view that owns
/// and refreshes its own tracking area does. Clicks pass through to the button.
/// Reports the pointer's x inside the item (nil when it leaves), so the ♪ zone and the lyrics zone can
/// behave differently.
private final class HoverTrackingView: NSView {
    private let onMove: (CGFloat?) -> Void
    private var area: NSTrackingArea?

    init(onMove: @escaping (CGFloat?) -> Void) {
        self.onMove = onMove
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { onMove(convert(event.locationInWindow, from: nil).x) }
    override func mouseMoved(with event: NSEvent) { onMove(convert(event.locationInWindow, from: nil).x) }
    override func mouseExited(with event: NSEvent) { onMove(nil) }
}

/// Hosting view that lets clicks fall through to the status bar button.
private final class PassthroughHostingView<V: View>: NSHostingView<V> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class StatusItemController: NSObject {
    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: 22)
    private let popover = NSPopover()
    /// Panel fade in/out. The system popover animation took ~0.58 s from click to fully shown.
    static let fadeDuration: TimeInterval = 0.2
    private let hover = HoverState()
    private let panelState = PanelState()
    /// Our own open/closed state. `popover.isShown` stays true during the close animation, so a quick
    /// third click used to be read as "close" and was swallowed.
    private var panelOpen = false
    private var outsideClickMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var settingsWindow: NSWindow?

    init(model: AppModel) {
        self.model = model
        super.init()
        guard let button = statusItem.button else { return }
        let host = PassthroughHostingView(rootView: StatusBarView(model: model, hover: hover) { [weak self] w in
            self?.statusItem.length = w
        })
        host.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            host.topAnchor.constraint(equalTo: button.topAnchor),
            host.bottomAnchor.constraint(equalTo: button.bottomAnchor),
        ])
        // Hover tracking for the compact media controls.
        // Controls only over the lyrics zone; the ♪ zone always stays the "open panel" spot.
        let tracker = HoverTrackingView { [weak self] x in
            guard let self else { return }
            let overLyrics = x.map { $0 >= StatusBarView.iconWidth } ?? false
            if self.hover.isHovering != overLyrics { self.hover.isHovering = overLyrics }
        }
        tracker.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(tracker)
        NSLayoutConstraint.activate([
            tracker.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            tracker.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            tracker.topAnchor.constraint(equalTo: button.topAnchor),
            tracker.bottomAnchor.constraint(equalTo: button.bottomAnchor),
        ])
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        // Closing on outside clicks is handled here (see openPanel), not by .transient: the transient
        // auto-close raced with the status item's own toggle on the same click.
        popover.behavior = .applicationDefined
        popover.animates = false // we fade the window ourselves (see fadeDuration)
        popover.contentViewController = NSHostingController(rootView: PanelView(model: model, settings: model.settings, state: panelState) { [weak self] in
            self?.openSettings()
        })
    }

    /// Left click toggles the lyrics panel; right click (or Control-click) shows the context menu.
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showContextMenu()
        } else if let target = hoverControlHit(event, in: sender) {
            Task {
                switch target {
                case .previous: await model.previousTrack()
                case .playPause: await model.playPause()
                case .next: await model.nextTrack()
                }
            }
        } else {
            togglePopover(sender)
        }
    }

    /// Which compact control a click landed on, if the controls are showing.
    private func hoverControlHit(_ event: NSEvent?, in button: NSStatusBarButton) -> HoverControls.Button? {
        guard event != nil, model.settings.hoverControls, hover.isHovering, model.track != nil else { return nil }
        // The action's event is a synthetic one pinned to the button's centre (its location is the same
        // for every click), so take the real pointer position on screen relative to the item's window.
        guard let window = button.window else { return nil }
        let x = NSEvent.mouseLocation.x - window.frame.minX
        return HoverControls(textOriginX: Double(StatusBarView.iconWidth), textWidth: model.settings.width).button(atX: Double(x))
    }


    private func showContextMenu() {
        closePanel()
        let menu = NSMenu()
        let hoverItem = NSMenuItem(title: "悬停显示播放控制", action: #selector(toggleHoverControls), keyEquivalent: "")
        hoverItem.target = self
        hoverItem.state = model.settings.hoverControls ? .on : .off
        menu.addItem(hoverItem)
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "设置…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        // Pop up at the click point just below the bar. (Assigning statusItem.menu would force the
        // menu to be at least as wide as the fixed-width status item.)
        guard let button = statusItem.button, let window = button.window else { return }
        let click = button.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let belowBar = button.isFlipped ? button.bounds.maxY + 4 : button.bounds.minY - 4
        menu.popUp(positioning: nil, at: NSPoint(x: click.x, y: belowBar), in: button)
    }

    @objc private func openSettingsFromMenu() { openSettings() }

    @objc private func toggleHoverControls() { model.settings.hoverControls.toggle() }

    private func togglePopover(_ sender: NSStatusBarButton) {
        panelOpen ? closePanel() : openPanel(sender)
    }

    private func openPanel(_ sender: NSStatusBarButton) {
        panelState.isVisible = true
        panelOpen = true
        if !popover.isShown {
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        } // else: still fading out from a quick close — just fade it back in
        guard let window = popover.contentViewController?.view.window else { return }
        window.makeKey()
        if window.alphaValue >= 1 { window.alphaValue = 0 }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Self.fadeDuration
            window.animator().alphaValue = 1
        })
        // Clicks in other apps / the desktop close the panel; so does switching away from the app.
        // Presses on our own status item also arrive here (the menu bar isn't one of our windows); those
        // are left to the toggle, otherwise mouse-down closed the panel and mouse-up reopened it.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let itemFrame = self.statusItem.button?.window?.frame, itemFrame.contains(NSEvent.mouseLocation) { return }
                self.closePanel()
            }
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePanel() }
        }
    }

    private func closePanel() {
        guard panelOpen else { return }
        panelOpen = false
        // Our own fade (the popover's built-in animation is slower and not adjustable); then close and
        // stop rendering, unless it was reopened meanwhile.
        let window = popover.contentViewController?.view.window
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Self.fadeDuration
            window?.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.panelOpen else { return }
                self.popover.close()
                window?.alphaValue = 1
                self.panelState.isVisible = false
            }
        })
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m); outsideClickMonitor = nil }
        if let o = resignObserver { NotificationCenter.default.removeObserver(o); resignObserver = nil }
    }

    private func openSettings() {
        closePanel()
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model, settings: model.settings, state: SettingsState())))
            w.title = "LyricsBar 设置"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}


