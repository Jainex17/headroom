import AppKit
import Carbon.HIToolbox
import HeadroomCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class SnippetsModel: PickerModel {
    var search = "" { didSet { if search != oldValue { selected = 0; arrange() } } }
    private(set) var shown: [Snippet] = []
    private(set) var selected = 0
    private(set) var opened = 0
    /// The snippet in the form.
    var draft: Snippet?
    private(set) var problem: String?
    @ObservationIgnored var done: ((PickerResult) -> Void)?
    @ObservationIgnored private var store: SnippetStore?
    /// A text from the clipboard history. The next `open` puts it into the form.
    @ObservationIgnored var incoming: String?
    /// Unsaved drafts that made room for a text from the clipboard history.
    @ObservationIgnored private var waiting: [Snippet] = []
    /// The user came straight to the form and never saw the list, so Escape must not lead there.
    @ObservationIgnored private var skipsList = false

    var isEditing: Bool { draft != nil || isImporting }
    @ObservationIgnored private var isImporting = false
    var current: Snippet? { shown.indices.contains(selected) ? shown[selected] : nil }

    func open() {
        skipsList = incoming != nil
        if let incoming {
            if let draft { waiting.append(draft) }
            draft = Snippet(name: "", text: incoming)
        } else if draft == nil {
            // An unsaved draft is still there after a look at another window.
            draft = waiting.popLast()
        }
        incoming = nil
        // Also with a draft, because `save` writes to this store.
        attempt { store = try SnippetStore() }
        search = ""
        selected = 0
        opened += 1
        arrange()
    }

    private func attempt(_ action: () throws -> Void) {
        do {
            try action()
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    private func arrange() {
        let all = store?.snippets ?? []
        shown = all.enumerated().compactMap { place, snippet in
            let ranks = [Match.rank(search, in: snippet.name), Match.rank(search, in: snippet.keyword), snippet.text.localizedCaseInsensitiveContains(search) ? 5 : nil]
            return ranks.compactMap(\.self).min().map { (rank: $0, place: place, snippet: snippet) }
        }
        .sorted { ($0.rank, $0.place) < ($1.rank, $1.place) }.map(\.snippet)
        selected = min(selected, max(0, shown.count - 1))
    }

    func select(_ index: Int) { selected = index }
    func choose() { if let current { done?(.insert(current)) } else { NSSound.beep() } }
    func edit(_ snippet: Snippet) { draft = snippet }
    func new() { draft = Snippet(name: "", text: "") }

    /// Another snippet with the same keyword, which could never be used.
    var conflict: Snippet? { draft.flatMap { draft in store?.snippets.first { $0.id != draft.id && !draft.keyword.isEmpty && $0.keyword == draft.keyword } } }
    var canSave: Bool { store != nil && draft.map { !$0.text.isEmpty } == true && conflict == nil }

    func save() {
        guard var draft, canSave else { return NSSound.beep() }
        draft.keyword = draft.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.name.isEmpty { draft.name = String(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)) }
        attempt { try store?.save(draft) }
        if problem == nil { close(on: draft.id) }
    }

    func cancel() { close(on: draft?.id) }

    private func close(on id: UUID?) {
        draft = nil
        // From here on the user sees the list.
        skipsList = false
        opened += 1
        arrange()
        selected = shown.firstIndex { $0.id == id } ?? selected
    }

    func deleteCurrent() {
        guard let current else { return }
        attempt { try store?.delete(current.id) }
        arrange()
    }

    /// Reads the file Raycast's "Export Snippets" writes.
    func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Choose the file from Raycast's Export Snippets command"
        panel.level = .popUpMenu + 1
        isImporting = true
        NSApp.activate()
        panel.begin { [weak self] answer in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isImporting = false
                guard answer == .OK, let url = panel.url else { return }
                self.attempt { _ = try self.store?.add(raycast: Data(contentsOf: url)) }
                self.arrange()
            }
        }
    }

    func press(_ key: KeyPress) -> Bool {
        if draft != nil {
            if key.code == kVK_Escape {
                if skipsList {
                    // `PickerProcess` then goes back to the clipboard history.
                    draft = nil
                    return false
                }
                cancel()
            } else if key.isReturn, key.flags == .command { save() } else { return false }
            return true
        }
        switch (key.code, key.flags) {
        case (kVK_UpArrow, []): selected = max(0, selected - 1)
        case (kVK_DownArrow, []): selected = min(selected + 1, max(0, shown.count - 1))
        case (kVK_Delete, .command): deleteCurrent()
        case (_, .command) where key.characters == "n": new()
        case (_, .command) where key.characters == "e": if let current { edit(current) }
        case _ where key.isReturn: choose()
        default: return false
        }
        return true
    }
}

struct SnippetsPicker: View {
    static let size = NSSize(width: 720, height: 460)
    @Bindable var model: SnippetsModel

    var body: some View {
        // Another draft gets a new form, so the cursor starts in the name again.
        if let draft = model.draft { SnippetForm(model: model).id(draft.id) } else { picker }
    }

    private var picker: some View {
        PickerFrame(prompt: "Search snippets", search: $model.search, opened: model.opened) {
            if let problem = model.problem {
                Text(problem).foregroundStyle(Color.warning).padding()
            } else if let current = model.current {
                HStack(spacing: 0) {
                    list.frame(width: 300)
                    Divider().opacity(0.6)
                    ScrollView {
                        Text(current.text).font(.system(size: 12)).lineSpacing(2).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading).padding(16)
                    }
                }
            } else {
                VStack(spacing: 6) {
                    Text(model.search.isEmpty ? "No snippets yet" : "No match").fontWeight(.medium)
                    if model.search.isEmpty { Text("Save a text once and type a short keyword to get it anywhere.").foregroundStyle(Color.softInk) }
                }
            }
        } footer: {
            if model.current != nil {
                KeyHint(keys: "↩", text: Keyboard.isAllowed ? "Paste" : "Copy")
                KeyHint(keys: "⌘E", text: "Edit")
                KeyHint(keys: "⌘⌫", text: "Delete")
            }
            Spacer()
            Button("Import from Raycast...") { model.importFile() }.buttonStyle(SmallStyle())
            Button("New ⌘N") { model.new() }.buttonStyle(SmallStyle())
        }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(model.shown.enumerated()), id: \.element.id) { index, snippet in
                        HStack(spacing: 9) {
                            IconTile(symbol: "text.quote")
                            Text(snippet.name).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(snippet.keyword).font(.system(size: 11)).foregroundStyle(Color.softInk).lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 36)
                        .background(.primary.opacity(index == model.selected ? 0.12 : 0), in: .rect(cornerRadius: 10))
                        .contentShape(.rect)
                        .onTapGesture(count: 2) { model.select(index); model.choose() }
                        .simultaneousGesture(TapGesture().onEnded { model.select(index) })
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(index == model.selected ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(.horizontal, 8)
            }
            .contentMargins(.vertical, 8, for: .scrollContent)
            .onChange(of: model.current?.id) { _, id in if let id { scroll.scrollTo(id) } }
        }
    }
}

private struct SnippetForm: View {
    @Bindable var model: SnippetsModel
    @FocusState private var focus: Field?
    private enum Field { case name, keyword, text }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    field("Name", "Email address", text(\.name), .name)
                    field("Keyword", "!email", text(\.keyword), .keyword).frame(width: 200)
                }
                VStack(alignment: .leading, spacing: 5) {
                    label("Text")
                    TextEditor(text: text(\.text)).font(.system(size: 13)).scrollContentBackground(.hidden).focused($focus, equals: .text)
                        .padding(.horizontal, 6).padding(.vertical, 9).background(Color.card, in: .rect(cornerRadius: 10))
                }
                Text(model.conflict.map { "\"\($0.name)\" already uses this keyword." } ?? model.problem ?? "You can use {clipboard}, {date}, {time}, {datetime}, {day}, {uuid} and {cursor}.")
                    .font(.system(size: 11)).foregroundStyle(model.conflict != nil || model.problem != nil ? Color.warning : .softInk)
            }
            .padding(18)
            Divider().opacity(0.6)
            PickerFooter {
                KeyHint(keys: "⌘↩", text: "Save").opacity(model.canSave ? 1 : 0.5)
                KeyHint(keys: "esc", text: "Cancel")
                Spacer()
            }
        }
        .pickerLook()
        .onAppear { focus = .name }
    }

    private func text(_ path: WritableKeyPath<Snippet, String>) -> Binding<String> {
        Binding { model.draft?[keyPath: path] ?? "" } set: { model.draft?[keyPath: path] = $0 }
    }

    private func label(_ text: String) -> some View { Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.softInk) }

    private func field(_ title: String, _ prompt: String, _ text: Binding<String>, _ field: Field) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            label(title)
            TextField(prompt, text: text).textFieldStyle(.plain).focused($focus, equals: field)
                .padding(.horizontal, 10).frame(height: 32).background(Color.card, in: .rect(cornerRadius: 10))
        }
    }
}
