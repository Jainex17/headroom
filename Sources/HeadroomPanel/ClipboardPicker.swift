import AppKit
import Carbon.HIToolbox
import HeadroomCore
import ImageIO
import SwiftUI

enum ClipUse { case paste, plainText, copy }

@MainActor @Observable
final class ClipboardModel: PickerModel {
    var search = "" { didSet { if search != oldValue { selected = 0; reload() } } }
    private(set) var clips: [Clip] = []
    private(set) var selected = 0
    private(set) var opened = 0
    private(set) var canPaste = false
    /// Return pastes the text without its look, and Shift Return with it.
    private(set) var plainFirst = false
    private(set) var problem: String?
    @ObservationIgnored var done: ((PickerResult) -> Void)?
    @ObservationIgnored private var store: ClipStore?

    var current: Clip? { clips.indices.contains(selected) ? clips[selected] : nil }

    func open() {
        canPaste = Keyboard.isAllowed
        plainFirst = UserDefaults.standard.bool(forKey: PickerSettings.plain)
        search = ""
        selected = 0
        opened += 1
        reload()
    }

    func reload() {
        do {
            let store = try store ?? ClipStore()
            self.store = store
            let found = try store.clips(matching: search)
            guard found != clips else { return }
            // A new copy at the top must not move the choice to another clip.
            let kept = selected == 0 ? nil : current?.id
            clips = found
            selected = kept.flatMap { id in found.firstIndex { $0.id == id } } ?? min(selected, max(0, found.count - 1))
            problem = nil
        } catch { problem = "\(error)" }
    }

    func select(_ index: Int) { selected = index }
    func move(_ step: Int) { selected = min(max(0, selected + step), max(0, clips.count - 1)) }
    func chooseSelected(_ use: ClipUse) { choose(selected, use) }
    func pasteSelected(other: Bool = false) { choose(selected, plainFirst != other ? .plainText : .paste) }

    private func choose(_ index: Int, _ use: ClipUse) {
        guard clips.indices.contains(index), write(clips[index], plain: use == .plainText) else { return NSSound.beep() }
        done?(use == .copy ? .hide : .insert { Keyboard.paste() })
    }

    /// A picture has no text for a snippet. For files it is their paths, as in the preview.
    var canMakeSnippet: Bool { current.map { $0.kind != .image } ?? false }

    func makeSnippet() {
        guard canMakeSnippet, let current, let text = try? store?.plainText(of: current.id), !text.isEmpty else { return NSSound.beep() }
        done?(.newSnippet(text))
    }

    func press(_ key: KeyPress) -> Bool {
        if let number = key.number {
            choose(number - 1, plainFirst ? .plainText : .paste)
            return true
        }
        switch (key.code, key.flags) {
        case (kVK_UpArrow, []): move(-1)
        case (kVK_DownArrow, []): move(1)
        case (kVK_Delete, .command): deleteSelected()
        case (_, .command) where key.characters == "s": makeSnippet()
        case _ where key.isReturn: if key.flags.contains(.command) { chooseSelected(.copy) } else { pasteSelected(other: key.flags.contains(.shift)) }
        default: return false
        }
        return true
    }

    func deleteSelected() {
        guard let current else { return }
        try? store?.delete(current.id)
        reload()
    }

    /// False when the clip is gone.
    private func write(_ clip: Clip, plain: Bool) -> Bool {
        guard let store, var items = try? store.items(of: clip.id), !items.isEmpty else { return false }
        if plain, clip.kind != .image, let text = try? store.plainText(of: clip.id) { items = [[ClipContent.text: Data(text.utf8)]] }
        Clipboard.write(items)
        try? store.moveToTop(clip.id)
        return true
    }

    func text(of clip: Clip) -> String { (try? store?.plainText(of: clip.id, limit: 20_000)) ?? "" }
    func image(of clip: Clip) -> Data? { try? store?.items(of: clip.id).first?[ClipContent.png] }
}

struct ClipboardPicker: View {
    static let size = NSSize(width: 720, height: 460)
    @Bindable var model: ClipboardModel

    var body: some View {
        PickerFrame(prompt: "Search the clipboard history", search: $model.search, opened: model.opened) {
            if let clip = model.current {
                HStack(spacing: 0) {
                    list.frame(width: 300)
                    Divider().opacity(0.6)
                    ClipPreview(model: model, clip: clip).id(clip.id)
                }
            } else {
                VStack(spacing: 6) {
                    Text(model.problem != nil ? "The history cannot be read" : model.search.isEmpty ? "Nothing copied yet" : "No match").fontWeight(.medium)
                    Text(model.problem ?? (model.search.isEmpty ? "What you copy from now on shows up here." : "Try fewer letters.")).foregroundStyle(Color.softInk)
                }
            }
        } footer: {
            if model.canPaste {
                KeyHint(keys: "↩", text: model.plainFirst ? "Paste as plain text" : "Paste")
                KeyHint(keys: "⇧↩", text: model.plainFirst ? "Paste with formatting" : "Paste as plain text")
            } else {
                KeyHint(keys: "↩", text: "Copy")
            }
            KeyHint(keys: "⌘↩", text: "Only copy").opacity(model.canPaste ? 1 : 0)
            Spacer()
            if model.canMakeSnippet { KeyHint(keys: "⌘S", text: "Save as snippet") }
            if model.canPaste { KeyHint(keys: "⌘⌫", text: "Delete") } else {
                Button("Allow pasting...") { PickerSettings.askToPaste() }.buttonStyle(SmallStyle())
            }
        }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(model.clips.enumerated()), id: \.element.id) { index, clip in
                        ClipRow(clip: clip, number: index < 9 ? index + 1 : nil, on: index == model.selected)
                            .onTapGesture(count: 2) { model.select(index); model.pasteSelected() }
                            .simultaneousGesture(TapGesture().onEnded { model.select(index) })
                    }
                }
                .padding(.horizontal, 8)
            }
            .contentMargins(.vertical, 8, for: .scrollContent)
            .onChange(of: model.current?.id) { _, id in if let id { scroll.scrollTo(id) } }
            .onChange(of: model.opened) { if let id = model.clips.first?.id { scroll.scrollTo(id, anchor: .top) } }
        }
    }
}

private struct ClipRow: View {
    let clip: Clip
    let number: Int?
    let on: Bool

    var body: some View {
        HStack(spacing: 9) {
            IconTile(symbol: symbol)
            Text(clip.title).lineLimit(1).truncationMode(clip.kind == .files ? .middle : .tail)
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

    private var symbol: String {
        switch clip.kind {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .files: "doc"
        }
    }
}

private struct ClipPreview: View {
    let model: ClipboardModel
    let clip: Clip
    @State private var text = ""
    @State private var image: CGImage?

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if clip.kind == .image {
                    if let image {
                        Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit)
                            .frame(maxWidth: CGFloat(image.width) / 2, maxHeight: CGFloat(image.height) / 2)
                            .clipShape(.rect(cornerRadius: 8))
                    }
                } else {
                    ScrollView {
                        Text(text).font(.system(size: 12)).lineSpacing(2).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 6) {
                if let app { AppIcon(path: app.path).scaleEffect(0.62).frame(width: 16, height: 16); Text(app.name) }
                Spacer()
                Text(detail).monospacedDigit()
            }
            .font(.system(size: 11)).foregroundStyle(Color.softInk)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .task {
            guard clip.kind == .image else { return text = model.text(of: clip) }
            guard let data = model.image(of: clip) else { return }
            image = await Task.detached { Self.small(data) }.value
        }
    }

    private var app: (path: String, name: String)? {
        guard let id = clip.app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return (url.path, FileManager.default.displayName(atPath: url.path).replacing(/\.app$/, with: ""))
    }

    private var detail: String {
        let time = clip.date.formatted(date: .omitted, time: .shortened)
        let day = Format.day(clip.date)
        let size = clip.kind == .image ? clip.bytes.formatted(.byteCount(style: .file)) + ", " : ""
        return size + (day == "today" ? time : "\(day), \(time)")
    }

    /// A picture of the whole screen has millions of pixels. The preview needs a few hundred thousand.
    private nonisolated static func small(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 800,
        ] as CFDictionary)
    }
}
