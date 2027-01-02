import AppKit
import Carbon.HIToolbox
import HeadroomCore
import SwiftUI

struct Emoji: Hashable, Sendable {
    let text: String
    let name: String
    /// The name and the other search words, in small letters.
    let words: [String]
    let hasTones: Bool

    /// Light to dark. The first entry is the usual yellow.
    static let tones = ["", "\u{1F3FB}", "\u{1F3FC}", "\u{1F3FD}", "\u{1F3FE}", "\u{1F3FF}"]

    func with(tone: String) -> String {
        guard hasTones, !tone.isEmpty, let first = text.unicodeScalars.first else { return text }
        var rest = text.unicodeScalars.dropFirst()
        if rest.first == "\u{FE0F}" { rest = rest.dropFirst() }
        return String(first) + tone + String(String.UnicodeScalarView(rest))
    }

    /// 0 is best. Nil when a word of the search is missing.
    func rank(_ search: [String]) -> Int? {
        guard search.allSatisfy({ word in words.contains { $0.hasPrefix(word) } }) else { return nil }
        let wanted = search.joined(separator: " ")
        if name == wanted { return 0 }
        if name.hasPrefix(wanted) { return 1 }
        if words.contains(wanted) { return 2 }
        return name.contains(wanted) ? 3 : 4
    }

    static func load() -> [(group: String, emoji: [Emoji])] {
        #if DEBUG
        let file = Bundle.main.url(forResource: "emoji", withExtension: "tsv") ?? URL(filePath: #filePath).appending(path: "../../../Resources/emoji.tsv").standardized
        #else
        guard let file = Bundle.main.url(forResource: "emoji", withExtension: "tsv") else { return [] }
        #endif
        var groups: [(group: String, emoji: [Emoji])] = []
        for line in ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n") {
            if line.hasPrefix("= ") { groups.append((String(line.dropFirst(2)), [])) }
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 5, !groups.isEmpty else { continue }
            let text = String(parts[0])
            // Older versions of macOS cannot draw the newest ones.
            if let version = Double(parts[1]), version >= 16, !canDraw(text) { continue }
            let name = String(parts[3])
            let words = "\(name) \(parts[4])".lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "+" }.map(String.init)
            groups[groups.count - 1].emoji.append(Emoji(text: text, name: name, words: words, hasTones: parts[2] == "1"))
        }
        return groups
    }

    private static func canDraw(_ text: String) -> Bool {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(name: "Apple Color Emoji", size: 12) as Any]))
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        guard runs.count == 1, CTRunGetGlyphCount(runs[0]) == 1 else { return false }
        let attributes = CTRunGetAttributes(runs[0]) as NSDictionary
        return (attributes[kCTFontAttributeName] as? NSFont)?.fontName == "AppleColorEmoji"
    }
}

@MainActor @Observable
final class EmojiModel: PickerModel {
    static let columns = 12
    enum Line: Identifiable {
        case title(String)
        /// `start` is the place of the first one in `shown`. The emoji are here too, because a line can be drawn
        /// once more after a search has already changed `shown`.
        case cells(start: Int, [Emoji])

        var id: String {
            switch self {
            case .title(let title): title
            case .cells(let start, _): "\(start)"
            }
        }
    }

    var search = "" { didSet { if search != oldValue { arrange() } } }
    var tone = UserDefaults.standard.integer(forKey: "emojiTone") { didSet { UserDefaults.standard.set(tone, forKey: "emojiTone") } }
    private(set) var lines: [Line] = []
    private(set) var shown: [Emoji] = []
    private(set) var selected = 0
    private(set) var opened = 0
    private(set) var canPaste = false
    @ObservationIgnored var done: ((PickerResult) -> Void)?
    @ObservationIgnored private lazy var groups = Emoji.load()

    var current: Emoji? { shown.indices.contains(selected) ? shown[selected] : nil }
    func text(_ emoji: Emoji) -> String { emoji.with(tone: Emoji.tones[min(max(0, tone), 5)]) }

    func open() {
        canPaste = Keyboard.isAllowed
        search = ""
        opened += 1
        arrange()
    }

    private func arrange() {
        shown = []
        lines = []
        selected = 0
        let words = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        if words.isEmpty {
            let recent = UserDefaults.standard.stringArray(forKey: "recentEmoji") ?? []
            let known = Dictionary(groups.flatMap(\.emoji).map { ($0.text, $0) }) { first, _ in first }
            add("Recently used", recent.compactMap { known[$0] })
            for group in groups { add(group.group, group.emoji) }
        } else {
            let found = groups.flatMap(\.emoji).enumerated().compactMap { place, emoji in emoji.rank(words).map { (rank: $0, place: place, emoji: emoji) } }
            add(nil, found.sorted { ($0.rank, $0.place) < ($1.rank, $1.place) }.map(\.emoji))
        }
    }

    private func add(_ title: String?, _ emoji: [Emoji]) {
        guard !emoji.isEmpty else { return }
        if let title { lines.append(.title(title)) }
        for start in stride(from: 0, to: emoji.count, by: Self.columns) {
            lines.append(.cells(start: shown.count + start, Array(emoji[start..<min(start + Self.columns, emoji.count)])))
        }
        shown += emoji
    }

    private static func places(_ line: Line) -> Range<Int>? {
        if case .cells(let start, let emoji) = line { start..<start + emoji.count } else { nil }
    }

    /// The line the choice is in, to scroll to it.
    var selectedLine: String? { lines.first { Self.places($0)?.contains(selected) == true }?.id }

    func select(_ index: Int) { selected = index }
    func move(_ step: Int) { selected = min(max(0, selected + step), max(0, shown.count - 1)) }

    func move(rows step: Int) {
        let rows = lines.compactMap(Self.places)
        guard let row = rows.firstIndex(where: { $0.contains(selected) }), rows.indices.contains(row + step) else { return }
        let next = rows[row + step]
        selected = min(next.lowerBound + selected - rows[row].lowerBound, next.upperBound - 1)
    }

    func chooseSelected() {
        guard let current else { return NSSound.beep() }
        let recent = (UserDefaults.standard.stringArray(forKey: "recentEmoji") ?? []).filter { $0 != current.text }
        UserDefaults.standard.set(Array(([current.text] + recent).prefix(Self.columns * 2)), forKey: "recentEmoji")
        let text = text(current)
        // Typed like on a keyboard, so the clipboard keeps what is on it. Without permission it goes to the clipboard.
        if !canPaste { Clipboard.write([[ClipContent.text: Data(text.utf8)]]) }
        done?(canPaste ? .insert { Keyboard.type(text) } : .hide)
    }

    func press(_ key: KeyPress) -> Bool {
        switch (key.code, key.flags) {
        case (kVK_UpArrow, []): move(rows: -1)
        case (kVK_DownArrow, []): move(rows: 1)
        case (kVK_LeftArrow, []): move(-1)
        case (kVK_RightArrow, []): move(1)
        case _ where key.isReturn: chooseSelected()
        default: return false
        }
        return true
    }
}

struct EmojiPicker: View {
    /// The same as the list that opens it, so the window does not change its size on the way.
    static let size = EntryPicker.size
    private static let margin: CGFloat = 12
    @Bindable var model: EmojiModel

    var body: some View {
        PickerFrame(prompt: "Search emoji", search: $model.search, opened: model.opened) {
            if model.shown.isEmpty { Text("No match").foregroundStyle(Color.softInk) } else { grid }
        } footer: {
            if let current = model.current { Text(current.name) }
            Spacer()
            if !model.canPaste { Button("Allow pasting...") { PickerSettings.askToPaste() }.buttonStyle(SmallStyle()) }
            Menu {
                Picker("Skin tone", selection: $model.tone) {
                    ForEach(Emoji.tones.indices, id: \.self) { Text("✋" + Emoji.tones[$0]).tag($0) }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: { Text("✋" + Emoji.tones[min(max(0, model.tone), 5)]) }
            .menuStyle(.button).buttonStyle(.plain).fixedSize().help("Skin tone")
            KeyHint(keys: "↩", text: model.canPaste ? "Paste" : "Copy")
        }
    }

    private var grid: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.lines) { line in
                        switch line {
                        case .title(let title):
                            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.softInk)
                                .padding(.leading, 6).padding(.top, 10).padding(.bottom, 4)
                        case .cells(let start, let emoji):
                            HStack(spacing: 0) {
                                ForEach(emoji.indices, id: \.self) { cell(emoji[$0], at: start + $0) }
                            }
                        }
                    }
                }
                .padding(.horizontal, Self.margin)
            }
            .contentMargins(.vertical, 6, for: .scrollContent)
            .onChange(of: model.selected) { if let id = model.selectedLine { scroll.scrollTo(id) } }
            .onChange(of: model.opened) { if let id = model.lines.first?.id { scroll.scrollTo(id, anchor: .top) } }
            .onChange(of: model.search) { if let id = model.lines.first?.id { scroll.scrollTo(id, anchor: .top) } }
        }
    }

    private func cell(_ emoji: Emoji, at index: Int) -> some View {
        Text(model.text(emoji)).font(.system(size: 26)).fixedSize()
            .frame(width: (Self.size.width - Self.margin * 2) / CGFloat(EmojiModel.columns), height: 42)
            .background(.primary.opacity(index == model.selected ? 0.14 : 0), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
            .onTapGesture { model.select(index); model.chooseSelected() }
            .help(emoji.name)
            .accessibilityLabel(emoji.name)
            .accessibilityAddTraits(.isButton)
    }
}
