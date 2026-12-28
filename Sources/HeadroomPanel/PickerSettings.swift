import AppKit
import Carbon.HIToolbox
import HeadroomCore
import SwiftUI

/// A global shortcut, saved as "<key code> <modifiers> <name of the key>". The menu bar part reads the same text.
struct Shortcut: Equatable {
    var code: Int
    var modifiers: Int
    var key: String

    init?(_ text: String) {
        let parts = text.split(separator: " ", maxSplits: 2)
        guard parts.count == 3, let code = Int(parts[0]), let modifiers = Int(parts[1]) else { return nil }
        self.code = code
        self.modifiers = modifiers
        key = String(parts[2])
    }

    /// Nil without Command, Control or Option, because then the key could no longer be typed.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        code = Int(event.keyCode)
        modifiers = Self.symbols.reduce(0) { flags.contains($1.flag) ? $0 | $1.carbon : $0 }
        let typed = event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        key = Self.names[code] ?? (typed.isEmpty || typed == " " ? "Key \(code)" : typed)
    }

    var saved: String { "\(code) \(modifiers) \(key)" }
    var label: String { Self.symbols.filter { modifiers & $0.carbon != 0 }.map(\.symbol).joined() + key }

    private static let symbols: [(flag: NSEvent.ModifierFlags, carbon: Int, symbol: String)] = [
        (.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘"),
    ]
    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
}

/// The menu bar part watches these settings and follows a change at once.
@MainActor @Observable
final class PickerSettings {
    static let history = "clipboardHistory", expands = "expandSnippets", plain = "clipboardPlain"
    typealias Target = PickerKind

    var keepsHistory = UserDefaults.standard.bool(forKey: history) {
        didSet { UserDefaults.standard.set(keepsHistory, forKey: Self.history) }
    }
    var pastesPlain = UserDefaults.standard.bool(forKey: plain) {
        didSet { UserDefaults.standard.set(pastesPlain, forKey: Self.plain) }
    }
    var expandsSnippets = UserDefaults.standard.bool(forKey: expands) {
        didSet { UserDefaults.standard.set(expandsSnippets, forKey: Self.expands) }
    }
    private(set) var shortcuts: [Target: Shortcut] = [:]
    /// The shortcut that gets the next key press.
    var recording: Target?
    private(set) var canPaste = Keyboard.isAllowed

    init() {
        // The menu bar part has the same defaults.
        let standard: [Target: String] = [.apps: "49 2048 Space"]
        for target in Target.allCases {
            shortcuts[target] = Shortcut(UserDefaults.standard.string(forKey: Self.key(target)) ?? standard[target] ?? "")
        }
    }

    private static func key(_ target: Target) -> String { target.rawValue + "Shortcut" }

    /// True when the key press was for a shortcut that is being recorded.
    func record(_ event: NSEvent) -> Bool {
        guard let target = recording else { return false }
        if event.keyCode == kVK_Escape {
            recording = nil
        } else if event.keyCode == kVK_Delete, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
            save(nil, for: target)
        } else if let shortcut = Shortcut(event) {
            // Two windows cannot share one shortcut.
            for (other, taken) in shortcuts where other != target && taken.code == shortcut.code && taken.modifiers == shortcut.modifiers {
                save(nil, for: other)
            }
            save(shortcut, for: target)
        } else {
            NSSound.beep()
        }
        return true
    }

    private func save(_ shortcut: Shortcut?, for target: Target) {
        shortcuts[target] = shortcut
        UserDefaults.standard.set(shortcut?.saved ?? "", forKey: Self.key(target))
        recording = nil
    }

    func refresh() { canPaste = Keyboard.isAllowed }

    /// macOS shows its own question and opens the right page of System Settings.
    static func askToPaste() {
        // The constant of this name is a global variable, which Swift 6 does not allow here.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}

struct PickerSettingsCard: View {
    let model: AppModel
    @Bindable var settings: PickerSettings

    var body: some View {
        VStack(spacing: 0) {
            Row(title: "Clipboard history", subtitle: "Kept on this Mac only") {
                IconTile(symbol: "doc.on.clipboard")
            } trailing: { _ in
                Toggle("Clipboard history", isOn: $settings.keepsHistory).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            if settings.keepsHistory {
                Row(title: "Paste as plain text", subtitle: "Shift Return keeps the formatting") {
                    IconTile(symbol: "textformat")
                } trailing: { _ in
                    Toggle("Paste as plain text", isOn: $settings.pastesPlain).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
                Row(title: "Clear clipboard history...", action: { model.askToClearClipboard() }) { IconTile(symbol: "xmark.bin") } trailing: { _ in EmptyView() }
            }
            Row(title: "Expand snippets", subtitle: "Replaces a keyword as you type it") {
                IconTile(symbol: "text.quote")
            } trailing: { _ in
                Toggle("Expand snippets", isOn: $settings.expandsSnippets).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            Row(title: "Paste into other apps", subtitle: settings.canPaste ? nil : "For pasting and snippets") {
                IconTile(symbol: "accessibility")
            } trailing: { _ in
                if settings.canPaste { Text("On") } else { Button("Allow...") { PickerSettings.askToPaste() }.buttonStyle(SmallStyle()) }
            }
        }
        .card()
        .onAppear { settings.refresh() }
        VStack(spacing: 0) {
            shortcut(.apps, "Open Headroom", "square.grid.2x2")
            if settings.keepsHistory { shortcut(.clipboard, "Clipboard history", "doc.on.clipboard") }
            shortcut(.emoji, "Emoji", "face.smiling")
            shortcut(.snippets, "Snippets", "text.quote")
            shortcut(.awake, "Keep awake", "cup.and.saucer")
        }
        .card()
    }

    private func shortcut(_ target: PickerSettings.Target, _ title: String, _ symbol: String) -> some View {
        Row(title: title) { IconTile(symbol: symbol) } trailing: { _ in recorder(target) }
    }

    private func recorder(_ target: PickerSettings.Target) -> some View {
        let on = settings.recording == target
        return Button(on ? "Press keys" : settings.shortcuts[target]?.label ?? "None") { settings.recording = on ? nil : target }
            .buttonStyle(SmallStyle())
            .help(on ? "Escape keeps the old shortcut. Delete removes it." : "Click to change")
    }
}
