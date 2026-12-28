import AppKit
import Carbon.HIToolbox
import HeadroomCore
import ServiceManagement
import SwiftUI

/// What the pages of the welcome window show and change. Every change is saved at once, and the menu bar part follows it.
@MainActor @Observable
final class WelcomeModel {
    enum Page: Int, CaseIterable { case hello, shortcut, permissions, features, done }

    var page = Page.hello
    /// The same settings as in the panel: the shortcut and the switches for the history, plain pasting and snippets.
    let settings = PickerSettings()
    private(set) var canPaste = Keyboard.isAllowed
    private(set) var hasFullDiskAccess = AppModel.readFullDiskAccess()
    private(set) var opensAtLogin = false
    /// Why the chosen shortcut may do nothing, or nil.
    private(set) var clash: String?
    @ObservationIgnored var close: () -> Void = {}
    /// Called when a permission was just turned on, to bring the window back from behind System Settings.
    @ObservationIgnored var granted: () -> Void = {}

    var isFirst: Bool { page == Page.allCases.first }
    var isLast: Bool { page == Page.allCases.last }
    /// "⌥Space", or nil when the user removed it.
    var shortcut: String? { settings.shortcuts[.apps]?.label }

    func next() { if let next = Page(rawValue: page.rawValue + 1) { page = next } else { close() } }
    func back() { if let before = Page(rawValue: page.rawValue - 1) { page = before } }

    /// macOS does not tell when a permission changes, so the window asks every second while it is open.
    func refresh() {
        let paste = Keyboard.isAllowed, disk = AppModel.readFullDiskAccess(), clash = Self.clash(with: settings.shortcuts[.apps])
        let turnedOn = (paste && !canPaste) || (disk && !hasFullDiskAccess)
        if paste != canPaste { canPaste = paste }
        if disk != hasFullDiskAccess { hasFullDiskAccess = disk }
        if turnedOn { granted() }
        if clash != self.clash { self.clash = clash }
        Task {
            // This question can take macOS a while.
            let on = await Task.detached { SMAppService.mainApp.status == .enabled }.value
            if on != opensAtLogin { opensAtLogin = on }
        }
    }

    /// Another program gets these keys first, and macOS gives no error for that.
    private static func clash(with shortcut: Shortcut?) -> String? {
        guard let shortcut, shortcut.code == kVK_Space else { return nil }
        if shortcut.modifiers == cmdKey { return "macOS opens Spotlight with ⌘Space, so pick other keys." }
        if shortcut.modifiers == optionKey, !NSRunningApplication.runningApplications(withBundleIdentifier: "com.raycast.macos").isEmpty {
            return "Raycast is running and takes ⌥Space. Quit Raycast or pick other keys."
        }
        return nil
    }

    /// macOS shows its own question and opens the right page of System Settings.
    func askToPaste() { PickerSettings.askToPaste() }
    func askForFullDiskAccess() { AppModel.openFullDiskAccessSettings() }

    func setOpensAtLogin(_ on: Bool) {
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    #if DEBUG
    /// For pictures of the pages.
    func pretend(allowed: Bool) { (canPaste, hasFullDiskAccess, opensAtLogin) = (allowed, allowed, allowed) }
    #endif
}

/// Shows the welcome window: on the first start, and again from the settings.
@MainActor
final class WelcomeProcess: NSObject, NSApplicationDelegate {
    let model = WelcomeModel()
    private let first: Bool
    private var window: GlassWindow?
    private var monitor: Any?
    private var updates: Task<Void, Never>?

    /// `first` is the very first start of Headroom, when it also adds itself to the login items.
    init(first: Bool) {
        self.first = first
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if first { try? SMAppService.mainApp.register() }
        #if DEBUG
        if DebugSnapshots.runIfAsked(self) { return }
        #endif
        let window = GlassWindow(size: WelcomeScreen.size, content: WelcomeScreen(model: model))
        // A normal window, so System Settings can come in front of it when the user turns a permission on there.
        window.level = .normal
        window.collectionBehavior = [.fullScreenAuxiliary]
        window.isMovableByWindowBackground = true
        // The pages are always dark.
        window.appearance = NSAppearance(named: .darkAqua)
        let area = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? .zero
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.minY + (area.height - window.frame.height) * 0.55))
        self.window = window
        model.close = { NSApplication.shared.terminate(nil) }
        model.granted = { [weak window] in window?.orderFrontRegardless() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
        }
        updates = Task { [model] in
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        // Not made the key window, so it does not take the keys of the app the user is typing in.
        window.orderFrontRegardless()
    }

    private func handle(_ event: NSEvent) -> Bool {
        if model.settings.record(event) { return true }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard flags.isEmpty, event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter else { return false }
        model.next()
        return true
    }
}
