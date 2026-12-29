import AppKit
import Carbon.HIToolbox
import HeadroomCore
import SwiftUI

/// The windows a shortcut opens. The names are also in the menu bar part and in the settings.
enum PickerKind: String, CaseIterable { case clipboard, emoji, apps, snippets, awake, uninstall }

struct KeyPress {
    let code: Int
    let flags: NSEvent.ModifierFlags
    let characters: String?

    init(_ event: NSEvent) {
        code = Int(event.keyCode)
        flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        characters = event.charactersIgnoringModifiers
    }

    var isReturn: Bool { code == kVK_Return || code == kVK_ANSI_KeypadEnter }
    /// ⌘1 to ⌘9
    var number: Int? { flags == .command ? characters.flatMap { Int($0) }.flatMap { 1...9 ~= $0 ? $0 : nil } : nil }
}

@MainActor protocol PickerModel: AnyObject {
    func open()
    /// Called now and then while the window is open.
    func reload()
    /// True when the key did something. Everything else goes to the text field.
    func press(_ key: KeyPress) -> Bool
    /// A click in another app does not close the window.
    var isEditing: Bool { get }
}

extension PickerModel {
    func reload() {}
    var isEditing: Bool { false }
}

/// What a window can ask for once the user made a choice.
enum PickerResult {
    case hide
    case show(PickerKind)
    /// Open the form for a new snippet with this text.
    case newSnippet(String)
    /// Show what goes with the app at this path.
    case uninstall(String)
    /// Close the window, then do this in the app below.
    case insert(@MainActor () async -> Void)
}

/// Shows one of the windows over the app the user works in, and puts the choice into that app.
@MainActor
final class PickerProcess: NSObject, NSApplicationDelegate {
    /// Starting a program with a window takes macOS over 100 ms. While this one is still loaded, a window opens in about 25 ms.
    /// It does nothing while it is hidden, and it quits at once when memory gets tight.
    private static let linger = Duration.seconds(30 * 60)
    /// When memory is tight already, only long enough to pick a second thing.
    private static let shortLinger = Duration.seconds(30)

    private var kind: PickerKind
    /// The windows this one was opened from, the first one first. Escape goes back one instead of closing.
    private var back: [PickerKind] = []
    let clipboard = ClipboardModel()
    let emoji = EmojiModel()
    let apps = AppsModel()
    let snippets = SnippetsModel()
    let awake = AwakeModel()
    let uninstall = UninstallModel()
    private var windows: [PickerKind: GlassWindow] = [:]
    private var input: DispatchSourceRead?
    private var pressure: DispatchSourceMemoryPressure?
    private var monitors: [Any] = []
    private var quitting: Task<Void, Never>?
    private var updates: Task<Void, Never>?

    init(_ kind: PickerKind) {
        self.kind = kind
        super.init()
    }

    private func model(_ kind: PickerKind) -> any PickerModel {
        switch kind {
        case .clipboard: clipboard
        case .emoji: emoji
        case .apps: apps
        case .snippets: snippets
        case .awake: awake
        case .uninstall: uninstall
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The menu bar part writes the name of a window here when a shortcut is pressed while this still runs.
        let source = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        source.setEventHandler { [weak self] in
            var bytes = [UInt8](repeating: 0, count: 256)
            let count = read(STDIN_FILENO, &bytes, bytes.count)
            MainActor.assumeIsolated {
                // The menu bar part quit, so nothing can ask for a window again.
                guard count > 0 else { return self?.lostParent() ?? () }
                let names = String(decoding: bytes.prefix(count), as: UTF8.self).split(separator: "\n")
                if let kind = names.last.flatMap({ PickerKind(rawValue: String($0)) }) { self?.toggle(kind) }
            }
        }
        source.activate()
        input = source

        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated { if let self, !self.isOpen, !self.isBusy, !self.uninstall.isMoving { NSApplication.shared.terminate(nil) } }
        }
        pressure.activate()
        self.pressure = pressure
        let done: (PickerResult) -> Void = { [weak self] in self?.finish($0) }
        clipboard.done = done
        emoji.done = done
        apps.done = done
        snippets.done = done
        awake.done = done
        uninstall.done = done
        show(kind)
        #if DEBUG
        DebugSnapshots.runIfAsked(self, kind)
        DebugSnapshots.chooseIfAsked(self, kind)
        #endif
    }

    func window(_ kind: PickerKind) -> GlassWindow {
        if let window = windows[kind] { return window }
        let window = switch kind {
        case .clipboard: GlassWindow(size: ClipboardPicker.size, content: ClipboardPicker(model: clipboard))
        case .emoji: GlassWindow(size: EmojiPicker.size, content: EmojiPicker(model: emoji))
        case .apps: GlassWindow(size: EntryPicker.size, content: EntryPicker(model: apps))
        case .snippets: GlassWindow(size: SnippetsPicker.size, content: SnippetsPicker(model: snippets))
        case .awake: GlassWindow(size: EntryPicker.size, content: EntryPicker(model: awake))
        case .uninstall: GlassWindow(size: EntryPicker.size, content: EntryPicker(model: uninstall))
        }
        windows[kind] = window
        return window
    }

    private var isOpen: Bool { windows.values.contains(where: \.isVisible) }
    private var hasParent = true

    private func lostParent() {
        input?.cancel()
        hasParent = false
        if !isOpen { quitLater() }
    }

    private func quitLater() {
        let wait = !hasParent ? Duration.seconds(2) : Self.memoryIsTight ? Self.shortLinger : Self.linger
        quitting?.cancel()
        quitting = Task {
            try? await Task.sleep(for: wait)
            // A move to the Trash finishes first.
            while !Task.isCancelled, uninstall.isMoving { try? await Task.sleep(for: .seconds(1)) }
            if !Task.isCancelled { NSApplication.shared.terminate(nil) }
        }
    }

    private static var memoryIsTight: Bool {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        return level > 1
    }
    /// True while a choice is on its way into the app below.
    private var isBusy = false

    /// Only while a window is open, so a hidden one is not woken by every click.
    private func watchInput(_ on: Bool) {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        guard on else { return }
        if let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { if let self, !self.model(self.kind).isEditing { self.hide() } }
        }) { monitors.append(clicks) }
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
        }) { monitors.append(keys) }
    }

    /// The shortcut also closes a window that was opened from the one it stands for.
    private func toggle(_ kind: PickerKind) {
        let wasOpen = windows[kind]?.isVisible == true || (isOpen && back.contains(kind))
        hide()
        if !wasOpen { show(kind) }
    }

    /// Shows another window in place of the open one.
    private func change(to kind: PickerKind, back: [PickerKind]) {
        #if DEBUG
        if DebugSnapshots.keepsOpen { return }
        #endif
        windows.values.forEach { $0.orderOut(nil) }
        show(kind, back: back)
    }

    private func finish(_ result: PickerResult) {
        if case .show(let next) = result { return change(to: next, back: back + [kind]) }
        if case .newSnippet(let text) = result {
            snippets.incoming = text
            return change(to: .snippets, back: back + [kind])
        }
        if case .uninstall(let path) = result {
            uninstall.incoming = path
            return change(to: .uninstall, back: back + [kind])
        }
        hide()
        switch result {
        case .hide, .show, .newSnippet, .uninstall: break
        case .insert(let action):
            guard Keyboard.isAllowed else { return }
            isBusy = true
            Task {
                defer { isBusy = false }
                // The app below needs a moment to get the keyboard back.
                try? await Task.sleep(for: .milliseconds(80))
                await action()
            }
        }
    }

    private func show(_ kind: PickerKind, back: [PickerKind] = []) {
        quitting?.cancel()
        updates?.cancel()
        self.kind = kind
        self.back = back
        let model = model(kind)
        model.open()
        updates = Task {
            // A copy made just before the shortcut is saved by now.
            var pause = Duration.milliseconds(150)
            while !Task.isCancelled {
                try? await Task.sleep(for: pause)
                if !Task.isCancelled { model.reload() }
                pause = .milliseconds(700)
            }
        }
        let window = window(kind)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        // A bit above the middle, where the eyes are.
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.minY + (area.height - window.frame.height) * 0.6))
        #if DEBUG
        if DebugSnapshots.forReadme { return window.orderFrontRegardless() }
        #endif
        window.makeKeyAndOrderFront(nil)
        watchInput(true)
    }

    private func hide() {
        #if DEBUG
        if DebugSnapshots.keepsOpen { return }
        #endif
        updates?.cancel()
        guard isOpen else { return }
        windows.values.forEach { $0.orderOut(nil) }
        watchInput(false)
        // Gives back what drawing needed.
        malloc_zone_pressure_relief(nil, 0)
        quitLater()
    }

    private func handle(_ event: NSEvent) -> Bool {
        // The keys belong to the input method while it builds a character.
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let key = KeyPress(event)
        if model(kind).press(key) { return true }
        if key.code == kVK_Escape {
            if let last = back.last { change(to: last, back: Array(back.dropLast())) } else { hide() }
            return true
        }
        return key.flags == .command && Self.edit(key)
    }

    /// Without a menu bar, the usual shortcuts for text do nothing.
    private static func edit(_ key: KeyPress) -> Bool {
        let action: Selector? = switch key.characters {
        case "a": #selector(NSText.selectAll(_:))
        case "c": #selector(NSText.copy(_:))
        case "v": #selector(NSText.paste(_:))
        case "x": #selector(NSText.cut(_:))
        case "z": Selector(("undo:"))
        default: nil
        }
        return action.map { NSApp.sendAction($0, to: nil, from: nil) } ?? false
    }
}

extension View {
    /// The look of every window a shortcut opens.
    func pickerLook() -> some View {
        font(.system(size: 13))
            .scrollIndicators(.never)
            .background(Color.panel.opacity(PanelView.tint))
            .tint(.accent)
            .foregroundStyle(Color.ink)
    }
}

/// A search field at the top, the list, and a line of hints at the bottom.
struct PickerFrame<Content: View, Footer: View>: View {
    let prompt: String
    @Binding var search: String
    /// Changes each time the window opens.
    let opened: Int
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.softInk)
                TextField(prompt, text: $search).textFieldStyle(.plain).font(.system(size: 16)).focused($focused)
            }
            .padding(.horizontal, 18)
            .frame(height: 50)
            Divider().opacity(0.6)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider().opacity(0.6)
            PickerFooter { footer }
        }
        .pickerLook()
        .onAppear { focused = true }
        .onChange(of: opened) { focused = true }
    }
}

struct PickerFooter<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 14) { content }
            .font(.system(size: 11)).foregroundStyle(Color.softInk).lineLimit(1)
            .padding(.horizontal, 18)
            .frame(height: 34)
    }
}

struct KeyHint: View {
    let keys: String
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            Text(keys).fontWeight(.medium).padding(.horizontal, 5).frame(minWidth: 18, minHeight: 17).background(Color.tile, in: .rect(cornerRadius: 5))
            Text(text)
        }
    }
}
