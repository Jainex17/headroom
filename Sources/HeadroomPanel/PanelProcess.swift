import AppKit
import SwiftUI

/// The part that runs only while the panel is in use.
@MainActor
final class PanelProcess: NSObject, NSApplicationDelegate {
    /// Keeps a second click fast. After this the process quits and macOS takes its memory back.
    private static let linger = Duration.seconds(10)
    private static let cornerRadius: CGFloat = 22

    let model = AppModel()
    private let anchor: NSPoint
    private var window: NSPanel?
    private var signalSource: DispatchSourceSignal?
    private var monitors: [Any] = []
    private var quitting: Task<Void, Never>?
    private var hiddenAt = Date.distantPast

    init(anchor: NSPoint) {
        self.anchor = anchor
        super.init()
        model.warmUp()
    }

    private final class Window: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The menu bar part sends this signal when the icon is clicked again.
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.toggle() } }
        source.activate()
        signalSource = source

        let window = Window(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 500),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .popUpMenu
        window.isOpaque = false
        window.backgroundColor = .clear
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let content = NSHostingView(rootView: PanelView(model: model))
        content.autoresizingMask = [.width, .height]
        let background: NSView
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = Self.cornerRadius
            glass.contentView = content
            background = glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .popover
            blur.state = .active
            blur.addSubview(content)
            background = blur
        }
        // Clips to the round shape. Without this the shadow of the window is square.
        let shape = NSView()
        shape.wantsLayer = true
        shape.layer?.cornerRadius = Self.cornerRadius
        shape.layer?.cornerCurve = .continuous
        shape.layer?.masksToBounds = true
        window.contentView = shape
        background.frame = shape.bounds
        background.autoresizingMask = [.width, .height]
        shape.addSubview(background)
        content.frame = background.bounds
        window.hasShadow = true
        self.window = window

        // A click in another app closes the panel. Clicks inside it do not arrive here.
        if let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            #if DEBUG
            print("click outside at", NSEvent.mouseLocation, "window", event.windowNumber)
            if DebugSnapshots.keepsOpen { return }
            #endif
            MainActor.assumeIsolated { self?.hide() }
        }) { monitors.append(clicks) }
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, event.keyCode == 53, self.model.confirmation == nil else { return false }
                self.hide()
                return true
            }
            return handled ? nil : event
        }) { monitors.append(keys) }

        model.showPanel = { [weak self] in self?.show() }
        show()
        #if DEBUG
        DebugSnapshots.runIfAsked(self)
        #endif
    }

    #if DEBUG
    var frame: NSRect { window?.frame ?? .zero }
    /// Lays out and draws right now, to measure how long that takes.
    func draw() {
        window?.contentView?.layoutSubtreeIfNeeded()
        window?.displayIfNeeded()
        CATransaction.flush()
    }
    func setAppearance(_ name: NSAppearance.Name) { window?.appearance = NSAppearance(named: name) }
    #endif

    func toggle() {
        if window?.isVisible == true { return hide() }
        // The click on the icon has already closed the panel, so it must not open it again.
        if Date().timeIntervalSince(hiddenAt) > 0.4 { show() }
    }

    func show() {
        quitting?.cancel()
        guard let window else { return }
        let screen = NSScreen.screens.first { $0.frame.insetBy(dx: 0, dy: -1).contains(anchor) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        let x = min(max(anchor.x - 180, area.minX + 8), area.maxX - 368)
        window.setFrameOrigin(NSPoint(x: x, y: min(anchor.y, area.maxY) - 506))
        model.panelVisible = true
        window.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard let window, window.isVisible else { return }
        window.orderOut(nil)
        hiddenAt = Date()
        model.panelVisible = false
        quitting?.cancel()
        quitting = Task { [weak self] in
            try? await Task.sleep(for: Self.linger)
            // A scan or a move to the Trash finishes first.
            while !Task.isCancelled, let self, self.model.isWorking { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            NSApplication.shared.terminate(nil)
        }
    }
}
