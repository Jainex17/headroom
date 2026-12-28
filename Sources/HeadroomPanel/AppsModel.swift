import AppKit
import HeadroomCore

/// Opens apps, snippets and the other windows of Headroom.
@MainActor
final class AppsModel: EntryModel {
    private struct App { let name: String, path: String }
    private var apps: [App] = []
    private var snippets: [Snippet] = []
    private static let uses = "launches"
    /// What was opened last, the newest first.
    private static let recent = "recentEntries", recentCount = 6

    override var prompt: String { "Search apps, snippets and commands" }

    override func prepare() {
        apps = Self.findApps()
        snippets = (try? SnippetStore().snippets) ?? []
    }

    /// Reading the folders takes a few milliseconds, so there is no index to keep up to date.
    private static func findApps() -> [App] {
        let files = FileManager.default
        var found: [String: App] = [:]
        func add(_ folder: String, deep: Bool) {
            for name in (try? files.contentsOfDirectory(atPath: folder)) ?? [] where !name.hasPrefix(".") {
                let path = folder + "/" + name
                if name.hasSuffix(".app") {
                    let title = String(name.dropLast(4))
                    if found[title] == nil { found[title] = App(name: title, path: path) }
                } else if deep, !name.contains(".") {
                    add(path, deep: false)
                }
            }
        }
        #if DEBUG
        let own = !DebugSnapshots.forReadme
        #else
        let own = true
        #endif
        if own {
            add("/Applications", deep: true)
            add(NSHomeDirectory() + "/Applications", deep: true)
        }
        add("/System/Applications", deep: true)
        add("/System/Cryptexes/App/System/Applications", deep: false)
        let finder = "/System/Library/CoreServices/Finder.app"
        found["Finder"] = App(name: "Finder", path: finder)
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    override func entries(for search: String) -> [Entry] {
        let uses = UserDefaults.standard.dictionary(forKey: Self.uses) as? [String: Int] ?? [:]
        var all = commands
        all += apps.map { app in
            Entry(id: app.path, title: app.name, icon: .app(app.path)) { [weak self] in self?.launch(app) }
        }
        // "snippet" lists them all and "snippet mail" some of them. Fewer letters would put them among the apps with S.
        let asksForSnippets = search.count >= 3 && "snippets".hasPrefix(search.lowercased().prefix { $0 != " " })
        let texts = snippets.map { snippet in
            var aliases = asksForSnippets ? ["Snippet " + snippet.name, "Snippets " + snippet.name] : []
            if !snippet.keyword.isEmpty { aliases.append(snippet.keyword) }
            return Entry(id: snippet.id.uuidString, title: snippet.name, detail: snippet.keyword, aliases: aliases, text: snippet.text, icon: .symbol("text.quote"), verb: Keyboard.isAllowed ? "Paste" : "Copy") { [weak self] in
                Self.count(snippet.id.uuidString)
                self?.done?(.insert(snippet))
            }
        }
        // With nothing typed: what was opened last, then the rest with the most used first. A snippet shows up only once it was used.
        if search.isEmpty {
            let known = Dictionary((all + texts).map { ($0.id, $0) }) { first, _ in first }
            var first = (UserDefaults.standard.stringArray(forKey: Self.recent) ?? []).compactMap { known[$0] }
            let taken = Set(first.map(\.id))
            var rest = all.enumerated().filter { !taken.contains($0.element.id) }.sorted { (-(uses[$0.element.id] ?? 0), $0.offset) < (-(uses[$1.element.id] ?? 0), $1.offset) }.map(\.element)
            for place in first.indices { first[place].section = "Recent" }
            for place in rest.indices { rest[place].section = "Apps and commands" }
            return first + rest
        }
        all += texts
        // "awake 2h" works right here.
        if let request = AwakeRequest(search), ["awake", "coffee", "caffeinate", "keep"].contains(where: { search.lowercased().hasPrefix($0) }), let entry = AwakeModel.entry(for: request, done: { [weak self] in self?.done?(.hide) }) {
            return [entry]
        }
        // The best match first, then what is used most.
        return all.enumerated().compactMap { place, entry in
            let inText = search.count >= 3 && entry.text.localizedCaseInsensitiveContains(search) ? 5 : nil
            let rank = ([entry.title] + entry.aliases).compactMap { Match.rank(search, in: $0) }.min() ?? inText
            return rank.map { (rank: $0, uses: uses[entry.id] ?? 0, place: place, entry: entry) }
        }
            .sorted { ($0.rank, -$0.uses, $0.place) < ($1.rank, -$1.uses, $1.place) }
            .map(\.entry)
    }

    private var commands: [Entry] {
        [
            command(.clipboard, "Clipboard history", "doc.on.clipboard"), command(.emoji, "Emoji", "face.smiling"),
            command(.snippets, "Snippets", "text.quote"), command(.awake, "Keep awake", "cup.and.saucer", detail: AwakeModel.status, aliases: ["Caffeinate for", "Coffee", "Decaffeinate"]),
        ]
    }

    private func command(_ kind: PickerKind, _ title: String, _ symbol: String, detail: String? = nil, aliases: [String] = []) -> Entry {
        Entry(id: kind.rawValue, title: title, detail: detail, aliases: aliases, icon: .symbol(symbol)) { [weak self] in
            Self.count(kind.rawValue)
            self?.done?(.show(kind))
        }
    }

    private static func count(_ id: String) {
        var uses = UserDefaults.standard.dictionary(forKey: uses) as? [String: Int] ?? [:]
        uses[id, default: 0] += 1
        UserDefaults.standard.set(uses, forKey: Self.uses)
        let before = (UserDefaults.standard.stringArray(forKey: recent) ?? []).filter { $0 != id }
        UserDefaults.standard.set(Array(([id] + before).prefix(recentCount)), forKey: recent)
    }

    private func launch(_ app: App) {
        Self.count(app.path)
        done?(.hide)
        NSWorkspace.shared.openApplication(at: URL(filePath: app.path), configuration: .init()) { _, error in
            if error != nil { NSSound.beep() }
        }
    }
}

extension PickerResult {
    /// Without permission to paste, the text goes to the clipboard.
    @MainActor static func insert(_ snippet: Snippet) -> PickerResult {
        let filled = snippet.filled { NSPasteboard.general.string(forType: .string) ?? "" }
        if !Keyboard.isAllowed {
            Clipboard.write([[ClipContent.text: Data(filled.text.utf8)]])
            return .hide
        }
        return .insert { await Keyboard.insert(filled) }
    }
}
