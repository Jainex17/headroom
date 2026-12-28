import AppKit
import HeadroomCore
import Observation
import ServiceManagement
import SwiftUI

enum Screen: String {
    case memory = "Memory"
    case cpu = "CPU"
    case storage = "Storage"
    case cleanup = "Clean up"
    case settings = "Settings"
}

struct Confirmation: Identifiable {
    let id = UUID()
    let title: String
    var message: String
    let button: String
    let action: @MainActor () -> Void
}

struct Notice {
    let text: String
    var offersEmptyTrash = false
}

@MainActor @Observable
final class AppModel {
    /// Where the back button of Clean up goes.
    @ObservationIgnored private(set) var beforeCleanup = Screen.storage
    var screen = Screen(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .memory {
        didSet {
            guard screen != oldValue else { return }
            if screen == .cleanup, oldValue != .settings { beforeCleanup = oldValue }
            if screen != .settings { UserDefaults.standard.set(screen.rawValue, forKey: "tab") }
            tabChanged()
        }
    }
    /// Groups of rows the user opened.
    private(set) var openGroups: Set<String> = []
    var panelVisible = false { didSet { if panelVisible != oldValue { panelChanged() } } }
    var confirmation: Confirmation?
    var notice: Notice? { didSet { hideNoticeLater() } }
    @ObservationIgnored private var hidingNotice: Task<Void, Never>?
    /// True from a clean up until the Trash is emptied.
    private var hasTrashed = false

    private(set) var memory: MemorySnapshot?
    private(set) var disk: DiskSnapshot?

    private(set) var groups: [ProcessGroup] = []
    /// Percent of the whole Mac. Nil until two samples were taken, because it is a difference.
    private(set) var cpu: Double?
    /// What keeps the Mac awake, in words. Nil while it sleeps as usual.
    private(set) var awake: String? = AwakeModel.status
    private(set) var isHot = false
    /// While the pointer is over the list, rows keep their place so a click hits the right one.
    var holdOrder = false
    private var quitRequests: [String: Date] = [:]

    private(set) var scan: ScanResult?
    private(set) var scanProgress: ScanProgress?
    var openFolders: [String] = []

    private(set) var cleanupItems: [CleanupItem]?
    private(set) var findingCleanup = false
    private(set) var cleanupDate: Date?
    private(set) var history = CleanupHistory(log: AppModel.trashLog)
    /// What the user ticked or unticked.
    private var choices: [String: Bool] = [:]

    private(set) var busy: String?
    private(set) var hasFullDiskAccess = AppModel.readFullDiskAccess()
    private(set) var opensAtLogin = false
    let picker = PickerSettings()

    /// Opens the panel again when an answer is needed after it closed.
    @ObservationIgnored var showPanel: (() -> Void)?
    @ObservationIgnored private let sampler = ProcessSampler()
    @ObservationIgnored private var sampling: Task<Void, Never>?
    @ObservationIgnored private var scanControl: ScanControl?
    /// A search that began before a move to the Trash still lists what was moved.
    @ObservationIgnored private var moved: [String: Date] = [:]
    private func moved(since start: Date) -> Set<String> { Set(moved.filter { $0.value >= start }.keys) }
    @ObservationIgnored private var verdicts: [String: PathGuard.Verdict] = [:]
    @ObservationIgnored private let pathGuard = PathGuard()

    private nonisolated static let support = URL.applicationSupportDirectory.appending(path: "Headroom")
    private nonisolated static let scanFile = support.appending(path: "scan")
    /// Written by earlier versions.
    private nonisolated static let oldScanFile = support.appending(path: "scan.json")
    private nonisolated static let indexFile = support.appending(path: "index")
    private nonisolated static let cleanupFile = support.appending(path: "cleanup.json")
    private nonisolated static let trashLog = support.appending(path: "trash-log.tsv")

    /// The panel process must not quit during these.
    var isWorking: Bool { scanControl != nil || busy != nil }

    func toggleGroup(_ id: String) {
        withAnimation(Motion.move) { if openGroups.remove(id) == nil { openGroups.insert(id) } }
    }

    /// Long enough to read, and only while the panel is open.
    private func hideNoticeLater() {
        hidingNotice?.cancel()
        guard let notice else { return }
        hidingNotice = Task { [weak self] in
            var left = max(5, Double(notice.text.count) / 12)
            while left > 0 {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                if self.panelVisible { left -= 0.5 }
            }
            self?.notice = nil
        }
    }

    private func panelChanged() {
        sampling?.cancel()
        sampling = nil
        guard panelVisible else {
            holdOrder = false
            confirmation = nil
            return
        }
        measure()
        tabChanged()
    }

    /// Must stay quick, because the tab appears only after it. Slow questions to macOS run in the background.
    private func tabChanged() {
        guard panelVisible else { return }
        // The rows under the pointer are gone, and they do not always report that it left.
        holdOrder = false
        // The numbers are at most two seconds old, so the new tab shows them right away.
        groups = ProcessRules.sort(groups, by: order)
        hasFullDiskAccess = Self.readFullDiskAccess()
        Task { await refreshDisk() }
        Task {
            let on = await Task.detached { SMAppService.mainApp.status == .enabled }.value
            if on != opensAtLogin { opensAtLogin = on }
        }
        switch screen {
        case .memory, .cpu, .settings: break
        case .storage:
            if scan == nil { loadScan() } else { refreshOldScan() }
        case .cleanup:
            openCleanup()
        }
    }

    #if DEBUG
    /// Replaces the real numbers for the pictures in the README.
    func showExample() {
        isExample = true
        memory = Example.memory
        disk = Example.disk
        cpu = Example.cpu
        isHot = false
        scan = Example.scan
        cleanupItems = Example.cleanup
        cleanupDate = Date()
        groups = ProcessRules.sort(Example.groups, by: order)
    }
    @ObservationIgnored private var isExample = false
    #else
    private let isExample = false
    #endif

    // MARK: Memory and disk numbers

    private var order: ProcessOrder { screen == .cpu ? .cpu : .memory }

    private func refreshDisk() async {
        let value = await Task.detached { DiskSnapshot.read() }.value
        if let value, value != disk, !isExample { disk = value }
    }

    private func refreshMemory() {
        if !isExample, let value = MemorySnapshot.read(), value != memory { memory = value }
    }

    private func show(load: Double?) {
        if let load { cpu = load }
        let hot = [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
        if hot != isHot { isHot = hot }
    }

    /// Fills the first page before the window appears. CPU use is a difference between two samples, and this takes the first one.
    func warmUp() { Task { await fillFirstPage() } }

    func fillFirstPage() async {
        refreshMemory()
        await refreshProcesses()
        await refreshDisk()
    }

    /// Runs on every tab, so each tab has fresh numbers when it opens.
    private func measure() {
        sampling = Task { [weak self] in
            var pause = 500
            while !Task.isCancelled, let self {
                self.refreshAwake()
                self.refreshMemory()
                await self.refreshProcesses()
                try? await Task.sleep(for: .milliseconds(pause))
                pause = 2000
            }
        }
    }

    /// A timer, a schedule or the window for ⌥Space can change it while the panel is open.
    private func refreshAwake() {
        var status = AwakeModel.status
        #if DEBUG
        // For pictures of the button while it is on.
        if let example = ProcessInfo.processInfo.environment["HEADROOM_AWAKE"] { status = example }
        #endif
        if awake != status { awake = status }
    }

    func toggleAwake() {
        AwakeModel.toggle()
        refreshAwake()
    }

    // MARK: Processes

    func refreshProcesses() async {
        let sample = await sampler.sample()
        guard !isExample else { return }
        let fresh = ProcessRules.sort(sample.groups, by: order)
        if holdOrder, !groups.isEmpty {
            let old = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.items) })
            groups = Self.keepOrder(fresh, of: groups).map { group in
                var group = group
                if let items = old[group.id] { group.items = Self.keepOrder(group.items, of: items) }
                return group
            }
        } else {
            groups = fresh
        }
        show(load: sample.cpu)
        // Forget old requests, for example when the user kept the app open to save work.
        quitRequests = quitRequests.filter { Date().timeIntervalSince($0.value) < 30 }
    }

    private static func keepOrder<Item: Identifiable>(_ fresh: [Item], of old: [Item]) -> [Item] {
        let place = Dictionary(uniqueKeysWithValues: old.enumerated().map { ($1.id, $0) })
        return fresh.enumerated().sorted {
            (place[$0.element.id] ?? .max, $0.offset) < (place[$1.element.id] ?? .max, $1.offset)
        }.map(\.element)
    }

    enum QuitState { case idle, waiting, stuck }

    func quitState(_ key: String) -> QuitState {
        guard let date = quitRequests[key] else { return .idle }
        return Date().timeIntervalSince(date) > 5 ? .stuck : .waiting
    }

    static func key(_ item: ProcessItem) -> String { "\(item.id.pid)-\(item.id.start)" }

    func askToQuit(_ group: ProcessGroup, force: Bool) {
        ask(name: group.name, key: group.id, isApp: true, force: force) { ProcessKiller.quit(group, force: force) }
    }

    func askToQuit(_ item: ProcessItem, force: Bool) {
        ask(name: item.name, key: Self.key(item), isApp: false, force: force) { ProcessKiller.quit(item, force: force) }
    }

    private func ask(name: String, key: String, isApp: Bool, force: Bool, quit: @escaping @MainActor () -> QuitResult) {
        notice = nil
        let message = force ? "It closes right away. Unsaved work is lost."
            : isApp ? "It closes normally and can ask you to save your work."
            : "This stops the process. Whatever started it may start it again."
        confirmation = Confirmation(title: "\(force ? "Force quit" : "Quit") \(name)?", message: message, button: force ? "Force quit" : "Quit") { [weak self] in
            guard let self else { return }
            switch quit() {
            case .sent: self.quitRequests[key] = Date()
            case .alreadyGone: break
            case .refused: self.notice = Notice(text: "macOS needs \(name), so it stays open.")
            case .failed(let reason): self.notice = Notice(text: "\(name) did not quit. \(reason)")
            }
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                await self.refreshProcesses()
            }
        }
    }

    // MARK: Storage

    var currentFolder: StorageNode? { openFolders.last.flatMap { scan?.node(at: $0) } }

    /// Used space that the scan did not count.
    var uncounted: UInt64 {
        guard let scan, let disk else { return 0 }
        return disk.used - min(disk.used, scan.total)
    }

    /// Shows the last scan. Starts one if there is none.
    private func loadScan() {
        Task {
            let saved = await Self.readSavedScan()
            guard scan == nil, panelVisible else { return }
            guard let saved else { return startScan() }
            scan = saved
            refreshOldScan()
        }
    }

    /// Starts a full scan by itself only once, after the user allowed the private folders.
    /// Otherwise it stays quick, because a full scan is a burst of heavy work.
    private func refreshOldScan() {
        if hasFullDiskAccess, scan?.skipped.isEmpty == false { return startScan() }
        if let scan, Date().timeIntervalSince(scan.date) > 60 { startScan(.quick) }
    }

    nonisolated static func readSavedScan() async -> ScanResult? {
        await Task.detached {
            // Decoding needs far more memory than the result, so give that back right away.
            defer { malloc_zone_pressure_relief(nil, 0) }
            if let data = try? Data(contentsOf: scanFile, options: .mappedIfSafe) { return ScanFile.decode(data) }
            guard let data = try? Data(contentsOf: oldScanFile), let scan = try? JSONDecoder().decode(ScanResult.self, from: data) else { return nil }
            write(scan)
            return scan
        }.value
    }

    func startScan(_ kind: ScanKind = .quickOrFull) {
        guard scanControl == nil else { return }
        let control = ScanControl()
        let start = Date()
        scanControl = control
        scanProgress = ScanProgress()
        notice = nil
        Task { [weak self] in
            while let self, self.scanControl === control {
                self.scanProgress = control.progress
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        Task {
            let home = NSHomeDirectory()
            let skipping = hasFullDiskAccess ? [] : Set(Self.privateFolders.map { home + "/" + $0 })
            let result = await StorageScanner.scan(roots: ScanRoot.standard(home: home), skipping: skipping, control: control, kind: kind, index: Self.indexFile)
            scanControl = nil
            scanProgress = nil
            guard var result else { return }
            for path in moved(since: start) { _ = result.remove(path) }
            scan = result
            verdicts = [:]
            while let last = openFolders.last, result.node(at: last) == nil { openFolders.removeLast() }
            saveScan()
        }
    }

    func stopScan() { scanControl?.cancel() }

    private func saveScan() {
        guard let scan else { return }
        Task.detached(priority: .utility) {
            Self.write(scan)
        }
    }

    private nonisolated static func write(_ scan: ScanResult) {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        guard (try? ScanFile.encode(scan).write(to: scanFile, options: .atomic)) != nil else { return }
        try? FileManager.default.removeItem(at: oldScanFile)
    }

    /// Nil when the item may be moved to the Trash, otherwise the reason it may not.
    func reasonToKeep(_ path: String) -> String? {
        let verdict = verdicts[path] ?? pathGuard.check(path)
        verdicts[path] = verdict
        if case .refused(let reason) = verdict { return reason }
        return nil
    }

    func showInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func askToTrash(_ node: StorageNode) {
        notice = nil
        let base = "\(Format.path(node.path))\nYou can put it back from the Trash."
        let request = Confirmation(title: "Move \"\(node.name)\" to the Trash?", message: "Checking size...\n" + base, button: "Move to Trash") { [weak self] in
            self?.trash([TrashRequest(path: node.path, identity: node.identity)], sizes: [node.path: node.size])
        }
        confirmation = request
        Task {
            // The scan can be hours old, so measure again.
            let size = await StorageScanner.freeableSize(node.path)
            if confirmation?.id == request.id { confirmation?.message = "Frees \(Format.disk(size)).\n" + base }
        }
    }

    // MARK: Clean up

    func isSelected(_ item: CleanupItem) -> Bool {
        item.usedBy == nil && (choices[item.path] ?? item.isOneClickSafe)
    }

    func select(_ items: [CleanupItem], _ on: Bool) {
        for item in items { choices[item.path] = on }
    }

    var selectedItems: [CleanupItem] { (cleanupItems ?? []).filter(isSelected) }

    private struct SavedCleanup: Codable {
        let date: Date
        let items: [CleanupItem]
    }

    /// Shows the last result at once and looks again only when it is older than five minutes.
    /// Every removal checks the item again, so an older list is safe to use.
    private func openCleanup() {
        if cleanupItems == nil, let data = try? Data(contentsOf: Self.cleanupFile),
            let saved = try? JSONDecoder().decode(SavedCleanup.self, from: data) {
            cleanupItems = saved.items
            cleanupDate = saved.date
        }
        if Date().timeIntervalSince(cleanupDate ?? .distantPast) > 300 { findCleanup() }
    }

    /// After cleaning, the same button gets the space back.
    var offersEmptyTrash: Bool { hasTrashed && selectedItems.isEmpty && busy == nil }

    func findCleanup() {
        guard !findingCleanup, !isExample else { return }
        findingCleanup = true
        let start = Date()
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> RunningApp? in
            guard let name = app.localizedName, let id = app.bundleIdentifier else { return nil }
            return RunningApp(name: name, bundleID: id)
        }
        var home = NSHomeDirectory()
        #if DEBUG
        home = ProcessInfo.processInfo.environment["HEADROOM_HOME"] ?? home
        #endif
        let finder = CleanupFinder(home: home, ownBundleID: Bundle.main.bundleIdentifier ?? "app.headroom", includeDownloads: hasFullDiskAccess) { id in
            guard id.contains("."), let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return app.deletingPathExtension().lastPathComponent
        }
        Task {
            let usage = await Task.detached { PathUsage.read() }.value
            let items = await finder.find(running: running, usage: usage)
            let gone = moved(since: start)
            cleanupItems = items.filter { !gone.contains($0.path) }
            cleanupDate = Date()
            findingCleanup = false
            saveCleanup()
        }
    }

    private func saveCleanup() {
        guard let cleanupItems, let cleanupDate else { return }
        try? FileManager.default.createDirectory(at: Self.support, withIntermediateDirectories: true)
        try? JSONEncoder().encode(SavedCleanup(date: cleanupDate, items: cleanupItems)).write(to: Self.cleanupFile, options: .atomic)
    }

    func askToClean() {
        let items = selectedItems
        guard !items.isEmpty else { return }
        notice = nil
        let size = items.reduce(0) { $0 + $1.size }
        confirmation = Confirmation(
            title: "Move \(Format.disk(size)) to the Trash?",
            message: items.map(\.title).joined(separator: ", ") + ".\nHeadroom checks each one again first. You can put them back from the Trash.", button: "Move to Trash"
        ) { [weak self] in self?.clean(items) }
    }

    func clean(_ items: [CleanupItem]) {
        trash(
            items.map { TrashRequest(path: $0.path, identity: $0.identity) },
            sizes: Dictionary(uniqueKeysWithValues: items.map { ($0.path, $0.size) }))
    }

    // MARK: Trash

    private func trash(_ requests: [TrashRequest], sizes: [String: UInt64]) {
        guard busy == nil else { return }
        busy = "Moving to the Trash..."
        Task {
            let outcome = await Task.detached { Trasher(log: Self.trashLog).trash(requests) }.value
            for path in outcome.moved { moved[path] = Date() }
            for path in outcome.moved { choices[path] = nil }
            cleanupItems?.removeAll { outcome.moved.contains($0.path) }
            history = CleanupHistory(log: Self.trashLog)
            saveCleanup()
            if !outcome.moved.isEmpty {
                hasTrashed = true
                // Clean up can run without the scan in memory, and the saved one must change too.
                if scan == nil { scan = await Self.readSavedScan() }
                for path in outcome.moved { _ = scan?.remove(path) }
                saveScan()
            }
            busy = nil
            await refreshDisk()

            var text: [String] = []
            if !outcome.moved.isEmpty {
                let size = outcome.moved.reduce(0) { $0 + (sizes[$1] ?? 0) }
                text.append("\(Format.disk(size)) is in the Trash. Empty it to get the space back.")
            }
            if let first = outcome.failures.first {
                let name = (first.path as NSString).lastPathComponent
                let more = outcome.failures.count > 1 ? " \(outcome.failures.count - 1) more stayed too." : ""
                text.append("\(name) stayed. \(first.reason)\(more)")
            }
            notice = Notice(text: text.joined(separator: " "), offersEmptyTrash: !outcome.moved.isEmpty)
        }
    }

    func askToEmptyTrash() {
        guard busy == nil else { return }
        notice = nil
        busy = "Asking Finder..."
        Task {
            defer {
                busy = nil
                // macOS may ask for permission here, and a click on its window closes the panel.
                if !panelVisible { showPanel?() }
            }
            do {
                let count = try await FinderTrash.count()
                guard count > 0 else { hasTrashed = false; notice = Notice(text: "The Trash is already empty."); return }
                confirmation = Confirmation(
                    title: "Empty the Trash?",
                    message: "This deletes everything in the Trash for good, \(count) \(count == 1 ? "item" : "items") in total. You cannot undo it.",
                    button: "Empty Trash"
                ) { [weak self] in self?.emptyTrash() }
            } catch { notice = Self.trashNotice(error) }
        }
    }

    private func emptyTrash() {
        busy = "Emptying the Trash..."
        Task {
            defer { busy = nil }
            do {
                let before = DiskSnapshot.read()?.available ?? 0
                try await FinderTrash.empty()
                hasTrashed = false
                await refreshDisk()
                let after = disk?.available ?? 0
                notice = Notice(text: after > before ? "Trash emptied. \(Format.disk(after - before)) more is free." : "Trash emptied.")
            } catch { notice = Self.trashNotice(error) }
        }
    }

    private static func trashNotice(_ error: Error) -> Notice {
        switch error {
        case FinderTrash.Failure.notPermitted:
            Notice(text: "Allow Headroom to control Finder in System Settings, Privacy & Security, Automation.")
        case FinderTrash.Failure.other(let text): Notice(text: "Finder could not do this. \(text)")
        default: Notice(text: error.localizedDescription)
        }
    }

    // MARK: Settings

    /// Without Full Disk Access these would each show a macOS prompt, so the scan leaves them out.
    static let privateFolders = [
        "Desktop", "Documents", "Downloads", "Pictures", "Music", "Movies", ".Trash",
        "Library/Containers", "Library/Group Containers", "Library/Mobile Documents", "Library/CloudStorage",
        "Library/Calendars", "Library/Reminders", "Library/Photos", "Library/Application Support/AddressBook",
    ]

    static func readFullDiskAccess() -> Bool {
        let path = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        guard let file = FileHandle(forReadingAtPath: path) else { return false }
        try? file.close()
        return true
    }

    func askToClearClipboard() {
        confirmation = Confirmation(
            title: "Clear the clipboard history?", message: "This deletes everything Headroom saved from your copies. You cannot undo it.",
            button: "Clear"
        ) { [weak self] in
            do {
                try ClipStore().deleteAll()
                self?.notice = Notice(text: "The clipboard history is empty.")
            } catch { self?.notice = Notice(text: "The history was not cleared. \(error)") }
        }
    }

    func openFullDiskAccessSettings() { Self.openFullDiskAccessSettings() }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// The welcome window is a program of its own, so it stays open when the panel closes.
    func showWelcome() {
        let program = Process()
        program.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        program.arguments = ["--welcome"]
        do { try program.run() } catch { notice = Notice(text: "The welcome window did not open. \(error.localizedDescription)") }
    }

    func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            notice = Notice(text: "macOS did not change the login setting. \(error.localizedDescription)")
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}
