import AppKit
import Carbon.HIToolbox

/// Puts text into the app in front, the way a keyboard would. Needs the Accessibility permission.
public enum Keyboard {
    /// On every key press Headroom makes, so the menu bar part does not take them for the user's.
    public static let mark: Int64 = 0x4865_6164

    public static var isAllowed: Bool { AXIsProcessTrusted() }

    public static func press(_ key: Int, flags: CGEventFlags = [], text: [UInt16] = []) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down) else { continue }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: mark)
            if !text.isEmpty { event.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
            event.post(tap: .cghidEventTap)
        }
    }

    public static func paste() { press(kVK_ANSI_V, flags: .maskCommand) }

    public static func type(_ text: String) {
        // One event carries about 20 characters. A character is never split over two events.
        var part: [UInt16] = []
        for character in text {
            let units = Array(String(character).utf16)
            if part.count + units.count > 20, !part.isEmpty {
                press(0, text: part)
                part = []
            }
            part += units
        }
        if !part.isEmpty { press(0, text: part) }
    }

    /// Types a short line. Longer text and text with line breaks is pasted, because a typed line break sends a chat message.
    /// The clipboard gets back what it had.
    @MainActor public static func insert(_ filled: Snippet.Filled, replacing count: Int = 0) async {
        for _ in 0..<count { press(kVK_Delete) }
        if filled.text.utf16.count <= 120, !filled.text.contains(where: \.isNewline) {
            type(filled.text)
        } else {
            let before = Clipboard.items()
            Clipboard.write([[ClipContent.text: Data(filled.text.utf8)]])
            let own = NSPasteboard.general.changeCount
            paste()
            // The app reads the clipboard when it handles the key press.
            try? await Task.sleep(for: .milliseconds(500))
            if NSPasteboard.general.changeCount == own { Clipboard.write(before) }
        }
        for _ in 0..<filled.back { press(kVK_LeftArrow) }
    }
}

public enum Clipboard {
    /// Everything that is on it now.
    static func items() -> [ClipContent.Item] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type.rawValue, $0) } })
        }
    }

    public static func write(_ items: [ClipContent.Item]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(items.enumerated().map { index, parts in
            let item = NSPasteboardItem()
            for (type, data) in parts { item.setData(data, forType: .init(type)) }
            if index == 0 { item.setData(Data([1]), forType: .init(ClipContent.ownMark)) }
            return item
        })
    }
}
