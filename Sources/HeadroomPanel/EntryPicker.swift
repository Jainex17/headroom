import AppKit
import Carbon.HIToolbox
import SwiftUI

/// One line in the app launcher or the list for staying awake.
struct Entry: Identifiable {
    enum Icon { case symbol(String), app(String) }

    let id: String
    var section: String?
    let title: String
    var detail: String?
    /// Other words that find it.
    var aliases: [String] = []
    /// A longer text that finds it too, after everything that fits by name.
    var text = ""
    let icon: Icon
    /// What Return does, for the hint at the bottom.
    var verb = "Open"
    /// What ⌘⌫ does.
    var removeVerb: String?
    var remove: (@MainActor () -> Void)?
    let run: @MainActor () -> Void
}

/// A search field with a list. The launcher and the awake list only say what is in it.
@MainActor @Observable
class EntryModel: PickerModel {
    var search = "" { didSet { if search != oldValue { selected = 0; arrange() } } }
    private(set) var entries: [Entry] = []
    private(set) var selected = 0
    private(set) var opened = 0
    @ObservationIgnored var done: ((PickerResult) -> Void)?

    var prompt: String { "" }
    /// Shown when nothing fits.
    var emptyHint: String { "No match" }
    func entries(for search: String) -> [Entry] { [] }
    func prepare() {}
    func reload() {}

    var current: Entry? { entries.indices.contains(selected) ? entries[selected] : nil }

    func open() {
        prepare()
        search = ""
        selected = 0
        opened += 1
        arrange()
    }

    /// Keeps the choice on the same line when the list changes around it.
    func arrange() {
        let kept = selected == 0 ? nil : current?.id
        entries = entries(for: search.trimmingCharacters(in: .whitespaces))
        selected = kept.flatMap { id in entries.firstIndex { $0.id == id } } ?? min(selected, max(0, entries.count - 1))
    }

    func select(_ index: Int) { selected = index }
    func run(_ index: Int) { if entries.indices.contains(index) { entries[index].run() } else { NSSound.beep() } }

    func press(_ key: KeyPress) -> Bool {
        if let number = key.number {
            run(number - 1)
            return true
        }
        switch (key.code, key.flags) {
        case (kVK_UpArrow, []): selected = max(0, selected - 1)
        case (kVK_DownArrow, []): selected = min(selected + 1, max(0, entries.count - 1))
        case (kVK_Delete, .command):
            guard let remove = current?.remove else { return false }
            remove()
        case _ where key.isReturn: run(selected)
        default: return false
        }
        return true
    }
}

struct EntryPicker: View {
    static let size = NSSize(width: 560, height: 420)
    @Bindable var model: EntryModel

    var body: some View {
        PickerFrame(prompt: model.prompt, search: $model.search, opened: model.opened) {
            if model.entries.isEmpty { Text(model.emptyHint).foregroundStyle(Color.softInk) } else { list }
        } footer: {
            if let current = model.current {
                KeyHint(keys: "↩", text: current.verb)
                Spacer()
                if let verb = current.removeVerb { KeyHint(keys: "⌘⌫", text: verb) }
            }
        }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                        VStack(alignment: .leading, spacing: 0) {
                            if let section = entry.section, index == 0 || model.entries[index - 1].section != section {
                                Text(section).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.softInk)
                                    .padding(.leading, 10).padding(.top, index == 0 ? 2 : 12).padding(.bottom, 4)
                            }
                            row(entry, number: index < 9 ? index + 1 : nil, on: index == model.selected)
                                .onTapGesture { model.select(index); model.run(index) }
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .contentMargins(.vertical, 8, for: .scrollContent)
            .onChange(of: model.current?.id) { _, id in if let id { scroll.scrollTo(id) } }
            .onChange(of: model.opened) { if let id = model.entries.first?.id { scroll.scrollTo(id, anchor: .top) } }
        }
    }

    private func row(_ entry: Entry, number: Int?, on: Bool) -> some View {
        HStack(spacing: 10) {
            Group {
                switch entry.icon {
                case .symbol(let name): IconTile(symbol: name)
                case .app(let path): AppIcon(path: path)
                }
            }
            .frame(width: 26, height: 26)
            Text(entry.title).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            if let detail = entry.detail { Text(detail).font(.system(size: 11)).foregroundStyle(Color.softInk).lineLimit(1) }
            Spacer(minLength: 4)
            if let number { Text("⌘\(number)").font(.system(size: 10, weight: .medium)).foregroundStyle(Color.faintInk) }
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(.primary.opacity(on ? 0.12 : 0), in: .rect(cornerRadius: 10))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
