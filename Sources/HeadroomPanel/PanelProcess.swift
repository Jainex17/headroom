import AppKit
import SwiftUI

/// The part that runs only while the panel is in use.
@MainActor
final class PanelProcess: NSObject, NSApplicationDelegate {
    /// Keeps the next click fast. After this the process quits and macOS takes its memory back.
    /// When memory gets tight, a hidden panel quits at once.
    static let linger = Duration.seconds(5 * 60)
    /// After the pointer was over the icon and no click came.
    private static let shortLinger = Duration.seconds(20)

    let model = AppModel()
    private var anchor: NSPoint
    /// Started because the pointer reached the icon. It gets everything ready and shows itself on the click.
    private let waits: Bool
    private var window: NSPanel?
    private var input: DispatchSourceRead?
    private var pressure: DispatchSourceMemoryPressure?
    private var isOpen = false
    private var monitors: [Any] = []
    private var quitting: Task<Void, Never>?
    private var hiddenAt = Date.distantPast

    init(anchor: NSPoint, waits: Bool = false) {
        self.anchor = anchor
        self.waits = waits
        super.init()
        model.warmUp()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The menu bar part writes the place of the icon here on every further click.
        // What it writes before this program is ready waits in the pipe, so no click gets lost.
        let source = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        source.setEventHandler { [weak self] in
            var bytes = [UInt8](repeating: 0, count: 256)
            let count = read(STDIN_FILENO, &bytes, bytes.count)
            MainActor.assumeIsolated {
                guard let self else { return }
                // The menu bar part quit, so no click will come.
                guard count > 0 else {
                    self.input?.cancel()
                    if !self.isOpen, self.waits { NSApplication.shared.terminate(nil) }
                    return
                }
                for line in String(decoding: bytes.prefix(count), as: UTF8.self).split(separator: "\n") {
                    let place = line.split(separator: " ").compactMap { Double($0) }
                    if place.count == 2 { self.anchor = NSPoint(x: place[0], y: place[1]) }
                    self.toggle()
                }
            }
        }
        source.activate()
        input = source

        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated { if let self, !self.isOpen, !self.model.isWorking { NSApplication.shared.terminate(nil) } }
        }
        pressure.activate()
        self.pressure = pressure

        let window = GlassWindow(size: PanelView.size, content: PanelView(model: model))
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
                if self?.model.picker.record(event) == true { return true }
                guard let self, event.keyCode == 53, self.model.confirmation == nil else { return false }
                self.hide()
                return true
            }
            return handled ? nil : event
        }) { monitors.append(keys) }

        model.showPanel = { [weak self] in self?.show() }
        if waits {
            // Loads the icons and lays out the first page, which is most of the work.
            Task {
                await model.fillFirstPage()
                window.contentView?.layoutSubtreeIfNeeded()
            }
            quitLater(after: Self.shortLinger)
        } else {
            show()
        }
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
        if isOpen { return hide() }
        // The click on the icon has already closed the panel, so it must not open it again.
        if Date().timeIntervalSince(hiddenAt) > 0.4 { show() }
    }

    func show() {
        quitting?.cancel()
        guard let window else { return }
        let screen = NSScreen.screens.first { $0.frame.insetBy(dx: 0, dy: -1).contains(anchor) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        let size = PanelView.size
        let x = min(max(anchor.x - size.width / 2, area.minX + 8), area.maxX - size.width - 8)
        // Below the menu bar, so the icon stays free for the click that closes the panel.
        window.setFrameOrigin(NSPoint(x: x, y: min(anchor.y, area.maxY) - size.height - 6))
        model.panelVisible = true
        isOpen = true
        #if DEBUG
        // For measurements while someone uses the Mac: two points of the window stay on the screen, so macOS still draws it, and it takes no keys.
        if ProcessInfo.processInfo.environment["HEADROOM_AWAY"] != nil {
            window.setFrameOrigin(NSPoint(x: area.minX + 40, y: (screen?.frame.minY ?? 0) + 2 - size.height))
            window.orderFrontRegardless()
            draw()
            print("drawn at", Date().timeIntervalSince1970)
            fflush(stdout)
            return
        }
        if DebugSnapshots.forReadme { return window.orderFrontRegardless() }
        #endif
        guard Motion.isOn, !window.isVisible else {
            window.alphaValue = 1
            return window.makeKeyAndOrderFront(nil)
        }
        // It takes clicks and keys from the first moment. Only the look takes a tenth of a second.
        let place = window.frame
        window.alphaValue = 0
        window.setFrameOrigin(NSPoint(x: place.minX, y: place.minY + 6))
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1
            window.animator().setFrame(place, display: false)
        }
    }

    func hide() {
        guard let window, isOpen else { return }
        isOpen = false
        window.orderOut(nil)
        hiddenAt = Date()
        model.picker.recording = nil
        model.panelVisible = false
        // Gives back what drawing needed.
        malloc_zone_pressure_relief(nil, 0)
        quitLater(after: input?.isCancelled == false ? Self.linger : .seconds(2))
    }

    private func quitLater(after wait: Duration) {
        quitting?.cancel()
        quitting = Task { [weak self] in
            try? await Task.sleep(for: wait)
            // A scan or a move to the Trash finishes first.
            while !Task.isCancelled, let self, self.model.isWorking { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            NSApplication.shared.terminate(nil)
        }
    }
}
