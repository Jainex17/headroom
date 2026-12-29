import AppKit
import Carbon.HIToolbox
import HeadroomCore

/// Lists what an app leaves behind before anything moves. ⌘↩ moves the app and the ticked files to the Trash.
@MainActor
final class UninstallModel: EntryModel {
    private enum Stage {
        case choosing
        case looking(InstalledApp)
        case review(InstalledApp, FileIdentity, UInt64, [Leftover])
        case moving(InstalledApp)
        case done(title: String, detail: String)
    }

    /// The app to show at the next `open`. Without one, the window lists all apps.
    var incoming: String?
    private var stage = Stage.choosing
    private var apps: [InstalledApp] = []
    private var removable: [InstalledApp] = []
    private var ticked: Set<String> = []
    /// Why the last try did not work.
    private var note: (title: String, detail: String)?
    /// Then Escape leaves the window instead of showing the list of apps.
    private var skipsList = false
    private var work: Task<Void, Never>?

    /// The program must not quit now.
    var isMoving: Bool { if case .moving = stage { true } else { false } }

    override var prompt: String {
        switch stage {
        case .choosing: "Choose an app to uninstall"
        case .looking(let app), .review(let app, _, _, _), .moving(let app): "Uninstall \(app.name)"
        case .done: "Uninstall"
        }
    }

    override var emptyHint: String {
        switch stage {
        case .looking: "Looking for its files"
        case .moving(let app): "Moving \(app.name) to the Trash"
        default: "No match"
        }
    }

    override func prepare() {
        // A move that still runs keeps its window.
        guard !isMoving else { return }
        work?.cancel()
        note = nil
        stage = .choosing
        skipsList = incoming != nil
        apps = InstalledApp.all()
        removable = apps.filter { InstalledApp.isRemovable($0.path) }
        if let path = incoming, let app = removable.first(where: { $0.path == path }) { look(at: app) }
        incoming = nil
    }

    private func show(_ stage: Stage) {
        self.stage = stage
        select(0)
        if search.isEmpty { arrange() } else { search = "" }
    }

    private func look(at app: InstalledApp) {
        show(.looking(app))
        let others = apps, mayLookEverywhere = AppModel.readFullDiskAccess()
        work = Task { [weak self] in
            guard let identity = FileIdentity.read(app.path) else { self?.show(.choosing); return }
            async let size = StorageScanner.measure([(app.path, false)]).first?.size ?? 0
            async let files = AppRemoval.leftovers(of: app, others: others, includePrivate: mayLookEverywhere)
            let found = await (size, files)
            guard let self, !Task.isCancelled else { return }
            self.ticked = Set(found.1.filter(\.isSure).map(\.path))
            self.show(.review(app, identity, found.0, found.1))
        }
    }

    override func entries(for search: String) -> [Entry] {
        switch stage {
        case .choosing:
            return removable.enumerated().compactMap { place, app in Match.rank(search, in: app.name).map { (rank: $0, place: place, app: app) } }
                .sorted { ($0.rank, $0.place) < ($1.rank, $1.place) }
                .map { found in Entry(id: found.app.path, title: found.app.name, icon: .app(found.app.path), verb: "Review") { [weak self] in self?.look(at: found.app) } }
        case .looking, .moving: return []
        case .review(let app, _, let size, let files): return review(app, size, files)
        case .done(let title, let detail):
            return [
                Entry(id: "done", title: title, detail: detail, icon: .symbol("checkmark"), verb: "Close") { [weak self] in self?.done?(.hide) },
                Entry(id: "trash", title: "Show the Trash", icon: .symbol("trash"), verb: "Open") { [weak self] in
                    self?.done?(.hide)
                    NSWorkspace.shared.open(URL.homeDirectory.appending(path: ".Trash"))
                },
            ]
        }
    }

    private func review(_ app: InstalledApp, _ size: UInt64, _ files: [Leftover]) -> [Entry] {
        var all: [Entry] = []
        if let note { all.append(Entry(id: "note", title: note.title, detail: note.detail, icon: .symbol("exclamationmark.triangle"), verb: "") {}) }
        all.append(Entry(id: app.path, title: app.name, detail: "The app", value: Self.size(size), icon: .app(app.path), verb: "") { NSSound.beep() })
        all += files.map { file in
            let on = ticked.contains(file.path)
            let name = (file.path as NSString).lastPathComponent
            let detail = switch file.reason {
            case .identifier: name
            case .similar: "\(name), may be another program's"
            case .name: "\(name), only has the same name"
            case .shared(let other): "\(name), \(other) may use it too"
            }
            return Entry(
                id: file.path, section: file.isSure ? "Files it leaves behind" : "Look first", title: file.kind, detail: detail, value: Self.size(file.size),
                icon: .check(on), verb: on ? "Keep" : "Remove too"
            ) { [weak self] in
                if self?.ticked.remove(file.path) == nil { self?.ticked.insert(file.path) }
                self?.arrange()
            }
        }
        if !AppModel.readFullDiskAccess() {
            all.append(Entry(id: "access", section: "Not checked", title: "Private folders", detail: "Need Full Disk Access", icon: .symbol("hand.raised"), verb: "Allow") { [weak self] in
                self?.done?(.hide)
                AppModel.openFullDiskAccessSettings()
            })
        }
        return all
    }

    /// Settings files are far below a megabyte.
    private static func size(_ bytes: UInt64) -> String { bytes < 1_000_000 ? "\(max(1, bytes / 1000)) KB" : Format.disk(bytes) }

    override var commit: (title: String, action: @MainActor () -> Void)? {
        guard case .review(let app, let identity, let size, let files) = stage else { return nil }
        let chosen = files.filter { ticked.contains($0.path) }
        let total = Self.size(chosen.reduce(size) { $0 + $1.size })
        let title = Self.running(app).isEmpty ? "Move \(total) to Trash" : "Quit \(app.name) and move \(total) to Trash"
        return (title, { [weak self] in self?.move(app, identity, size, files, chosen) })
    }

    private static func running(_ app: InstalledApp) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == app.path }
    }

    private func move(_ app: InstalledApp, _ identity: FileIdentity, _ size: UInt64, _ files: [Leftover], _ chosen: [Leftover]) {
        note = nil
        show(.moving(app))
        work = Task { [weak self] in
            // A normal quit, so the app can ask about unsaved work.
            Self.running(app).forEach { $0.terminate() }
            let stopped = await Self.waitUntilQuit(app)
            guard let self else { return }
            guard stopped else {
                self.note = ("\(app.name) is still open", "Close it, then try again")
                return self.show(.review(app, identity, size, files))
            }
            let outcome = await Task.detached {
                AppRemoval.remove(app, identity: identity, leftovers: chosen, with: Trasher(pathGuard: PathGuard(removing: app), log: Trasher.standardLog))
            }.value
            guard outcome.moved.contains(app.path) else {
                self.note = ("\(app.name) stayed", outcome.failures.first?.reason ?? "")
                return self.show(.review(app, identity, size, files))
            }
            let moved = Set(outcome.moved)
            let total = chosen.filter { moved.contains($0.path) }.reduce(size) { $0 + $1.size }
            let stayed = outcome.failures.isEmpty ? "" : outcome.failures.count == 1 ? " 1 file stayed." : " \(outcome.failures.count) files stayed."
            self.show(.done(title: "\(app.name) is in the Trash", detail: "Empty it to free \(Self.size(total)).\(stayed)"))
        }
    }

    /// Helpers of an app can run a moment longer. After two seconds they get a normal request to quit too.
    private static func waitUntilQuit(_ app: InstalledApp) async -> Bool {
        for step in 0..<40 {
            let left = await Task.detached { AppRemoval.processes(of: app) }.value
            if left.isEmpty { return true }
            if step == 8, running(app).isEmpty { left.forEach { _ = ProcessKiller.quit($0, force: false) } }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    override func press(_ key: KeyPress) -> Bool {
        if key.code == kVK_Escape, !skipsList {
            switch stage {
            case .looking, .review:
                work?.cancel()
                note = nil
                show(.choosing)
                return true
            default: return false
            }
        }
        return super.press(key)
    }
}
