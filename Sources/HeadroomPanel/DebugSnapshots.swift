#if DEBUG
import AppKit
import HeadroomCore
import SwiftUI

/// `HEADROOM_SNAPSHOTS=<folder> .build/debug/HeadroomPanel --panel 900 900` saves a picture of every screen, then quits.
@MainActor
enum DebugSnapshots {
    /// Clicks elsewhere must not end a measurement.
    nonisolated static var keepsOpen: Bool { ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] != nil }

    static func runIfAsked(_ panel: PanelProcess) {
        guard let folder = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else { return }
        let model = panel.model
        let part = ProcessInfo.processInfo.environment["HEADROOM_PART"]
        setvbuf(stdout, nil, _IONBF, 0)
        Task {
            if part == "timing" { return await timing() }
            if part == "compare" { return await compare() }
            if part == "memory" { return await memory(panel) }
            try? await Task.sleep(for: .seconds(1))
            if part == "actions" { return await actions(panel) }
            if part == "glass" { return await glass(panel, folder) }
            let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 360, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: PanelView(model: model).background(Color(nsColor: .windowBackgroundColor)))
            window.orderFrontRegardless()
            @MainActor func save(_ name: String) async {
                try? await Task.sleep(for: .milliseconds(700))
                guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
            }
            @MainActor func wait(_ done: () -> Bool) async {
                for _ in 0..<1000 where !done() { try? await Task.sleep(for: .milliseconds(250)) }
            }
            window.appearance = NSAppearance(named: .darkAqua)
            model.panelVisible = true
            if part == "storage" {
                let start = Date()
                model.screen = .storage
                model.startScan(ProcessInfo.processInfo.environment["HEADROOM_FULL"] != nil ? .full : .quickOrFull)
                await save("scanning")
                await wait { model.scanProgress == nil }
                print("scan seconds", Date().timeIntervalSince(start), "done", model.scanProgress == nil, "changed folders", model.scan?.changedFolders.map(String.init) ?? "full scan")
                await save("storage")
                model.openFolders = [NSHomeDirectory()]
                await save("home")
                NSApplication.shared.terminate(nil)
                return
            }
            model.screen = .memory
            await wait { !model.groups.isEmpty }
            await model.refreshProcesses()
            await save("memory")
            if let group = model.groups.first(where: \.canQuit) { model.askToQuit(group, force: false) }
            await save("confirm")
            model.confirmation = nil
            model.screen = .storage
            await wait { model.scan != nil && model.scanProgress == nil }
            await save("storage")
            model.openFolders = [NSHomeDirectory()]
            await save("folder")
            model.openFolders = []
            model.screen = .cleanup
            await wait { model.cleanupItems != nil && !model.findingCleanup }
            for item in model.cleanupItems ?? [] { print(item.size / 1_000_000, "MB", item.title, model.isSelected(item) ? "ticked" : "-", item.usedBy ?? "-") }
            await save("cleanup")
            let shown = (model.cleanupItems ?? []).filter { $0.usedBy == nil }
            if let item = shown.first(where: { !$0.onlyHere.isEmpty }) ?? shown.first(where: { $0.safety == .rebuildable }) { model.toggleGroup(item.path) }
            await save("cleanup-details")
            window.appearance = NSAppearance(named: .aqua)
            await save("cleanup-light")
            window.appearance = NSAppearance(named: .darkAqua)
            model.toggleGroup("used")
            model.askToClean()
            await save("cleanup-confirm")
            model.confirmation = nil
            model.select(model.cleanupItems ?? [], false)
            model.notice = Notice(text: "4.3 GB is in the Trash. Empty it to get the space back.", offersEmptyTrash: true)
            await save("cleanup-trashed")
            let shownAt = Date()
            await wait { model.notice == nil }
            print("toast gone after", Date().timeIntervalSince(shownAt))
            await save("cleanup-after")
            model.screen = .settings
            await save("settings")

            NSApplication.shared.terminate(nil)
        }
    }

    /// Pictures of the real window. Glass needs something behind it, so this shows its own backdrop there.
    private static func glass(_ panel: PanelProcess, _ folder: String) async {
        let model = panel.model
        let frame = panel.frame.insetBy(dx: -20, dy: -20)
        let backdrop = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.level = .init(NSWindow.Level.popUpMenu.rawValue - 1)
        backdrop.ignoresMouseEvents = true
        backdrop.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        func show(_ colors: [Color]) {
            let stripes = VStack(spacing: 0) { ForEach(0..<14, id: \.self) { Text("Some window text behind it").frame(maxWidth: .infinity, maxHeight: .infinity).background(colors[$0 % colors.count]) } }
            backdrop.contentView = NSHostingView(rootView: stripes.font(.title3))
            backdrop.orderFrontRegardless()
        }
        func save(_ name: String) async {
            await pause(1)
            // A program may take pictures of its own windows without permission, but Swift hides the call.
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return print("no capture call") }
            let top = (NSScreen.screens.first?.frame.maxY ?? 0) - frame.maxY
            let area = CGRect(x: frame.minX, y: top, width: frame.width, height: frame.height)
            guard let image = unsafeBitCast(symbol, to: Capture.self)(area, 1, 0, 0)?.takeRetainedValue() else { return print(name, "no picture") }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
            print(name, image.width, image.height)
        }
        panel.setAppearance(.darkAqua)
        // Pictures for the README.
        func gradient(_ colors: [Color]) {
            backdrop.contentView = NSHostingView(rootView: LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            backdrop.orderFrontRegardless()
        }
        gradient([Color(red: 0.86, green: 0.55, blue: 0.38), Color(red: 0.45, green: 0.22, blue: 0.2), Color(red: 0.2, green: 0.13, blue: 0.16)])
        model.screen = .cleanup
        for _ in 0..<60 where model.cleanupItems == nil || model.findingCleanup { await pause(0.5) }
        await save("clean-up")
        if let item = model.cleanupItems?.first(where: { $0.safety == .finishedWorktree && $0.usedBy == nil }) { model.toggleGroup(item.path) }
        await save("details")
        if let item = model.cleanupItems?.first(where: { $0.safety == .finishedWorktree && $0.usedBy == nil }) { model.toggleGroup(item.path) }
        model.screen = .storage
        for _ in 0..<120 where model.scan == nil || model.scanProgress != nil { await pause(0.5) }
        await save("storage")
        panel.setAppearance(.aqua)
        gradient([Color(red: 0.98, green: 0.86, blue: 0.74), Color(red: 0.9, green: 0.66, blue: 0.5)])
        model.screen = .cleanup
        await save("light")
        if ProcessInfo.processInfo.environment["HEADROOM_README"] != nil { return NSApplication.shared.terminate(nil) }
        panel.setAppearance(.darkAqua)
        show([.indigo, .black, .teal, .gray])
        model.screen = .cleanup
        await pause(3)
        await save("glass-dark")
        show([.white, .yellow, .white, .cyan])
        await save("glass-on-bright")
        model.notice = Notice(text: "2.8 GB is in the Trash. Empty it to get the space back.", offersEmptyTrash: true)
        await save("glass-toast")
        model.notice = nil
        if let group = model.groups.first(where: \.canQuit) { model.askToQuit(group, force: false) } else {
            model.confirmation = Confirmation(title: "Quit OrbStack?", message: "It closes normally and can ask you to save your work.", button: "Quit") {}
        }
        await save("glass-confirm")
        model.confirmation = nil
        panel.setAppearance(.aqua)
        await save("glass-light")
        NSApplication.shared.terminate(nil)
    }

    private static func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    /// Runs quick scans and a full one on the real disk and prints where they differ.
    private static func compare() async {
        let home = NSHomeDirectory()
        let index = FileManager.default.temporaryDirectory.appending(path: "headroom-compare-index")
        func scan(_ name: String, _ kind: ScanKind, _ index: URL?) async -> ScanResult? {
            let start = Date()
            let result = await StorageScanner.scan(roots: ScanRoot.standard(home: home), skipping: Set(AppModel.privateFolders.map { home + "/" + $0 }), kind: kind, index: index)
            var info = rusage_info_v4()
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
            }
            print(name, Int(Date().timeIntervalSince(start) * 1000), "ms, changed", result?.changedFolders ?? -1,
                "total", result?.total ?? 0, "highest memory", info.ri_lifetime_max_phys_footprint >> 20, "MB")
            return result
        }
        _ = await scan("full", .full, index)
        for pause in [1, 2, 5] {
            try? await Task.sleep(for: .seconds(pause))
            _ = await scan("quick", .quick, index)
        }
        try? await Task.sleep(for: .seconds(1))
        let quick = await scan("quick", .quick, index)
        let full = await scan("full", .full, nil)
        func sizes(_ node: StorageNode, _ all: inout [String: UInt64]) {
            all[node.path] = node.size
            node.children.forEach { sizes($0, &all) }
        }
        var a: [String: UInt64] = [:], b: [String: UInt64] = [:]
        quick?.roots.forEach { sizes($0, &a) }
        full?.roots.forEach { sizes($0, &b) }
        var c: [String: UInt64] = [:]
        await scan("quick", .quick, index)?.roots.forEach { sizes($0, &c) }
        let different = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }
        // Wrong before and after in the same way means the quick scan missed something.
        let missed = different.filter { a[$0] == c[$0] }
        print("listed", b.count, "different", different.count, "of these unchanged in the next quick scan", missed.count)
        for path in missed.sorted().prefix(20) { print(" ", path, "quick", a[path] ?? 0, "full", b[path] ?? 0) }
        try? FileManager.default.removeItem(at: index)
        NSApplication.shared.terminate(nil)
    }

    /// Prints how long each step behind a click takes.
    private static func timing() async {
        func time(_ name: String, _ work: () async -> Void) async {
            let start = DispatchTime.now().uptimeNanoseconds
            await work()
            print(name, (DispatchTime.now().uptimeNanoseconds - start) / 1000, "us")
        }
        var started = timeval()
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&name, 4, &info, &size, nil, 0)
        started = info.kp_proc.p_starttime
        print("process start to panel shown", Int((Date().timeIntervalSince1970 - Double(started.tv_sec) - Double(started.tv_usec) / 1e6) * 1000), "ms")
        let sampler = ProcessSampler()
        await time("first process list") { _ = await sampler.sample() }
        await time("next process list") { _ = await sampler.sample() }
        await time("memory numbers") { _ = MemorySnapshot.read() }
        await time("disk numbers") { _ = DiskSnapshot.read() }
        await time("in use check") { _ = PathUsage.read() }
        await time("load saved scan") { _ = await AppModel.readSavedScan() }
        NSApplication.shared.terminate(nil)
    }

    /// Prints the app's memory while each tab is used and after the panel closes.
    private static func memory(_ panel: PanelProcess) async {
        let model = panel.model
        func report(_ stage: String) {
            var info = rusage_info_v4()
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
            }
            print(stage, info.ri_phys_footprint >> 20, "MB, highest", info.ri_lifetime_max_phys_footprint >> 20, "MB, open", model.panelVisible)
        }
        for screen in [Screen.memory, .storage, .cleanup, .settings] {
            model.screen = screen
            await pause(screen == .cleanup ? 8 : 4)
            report("\(screen)")
            if screen == .storage { print("folders loaded", model.scan?.roots.count ?? 0) }
        }
        panel.hide()
        await pause(2)
        report("hidden")
        NSApplication.shared.terminate(nil)
    }

    /// Uses only a process and a file made here.
    private static func actions(_ panel: PanelProcess) async {
        let model = panel.model
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["987"]
        try? child.run()
        await model.refreshProcesses()
        if let item = model.groups.flatMap(\.items).first(where: { $0.id.pid == child.processIdentifier }) {
            model.askToQuit(item, force: false)
            model.confirmation?.action()
        }
        await pause(1)
        print("sleep still running", child.isRunning, "listed", model.groups.flatMap(\.items).contains { $0.id.pid == child.processIdentifier })

        let path = NSHomeDirectory() + "/headroom-test-\(UUID().uuidString).bin"
        FileManager.default.createFile(atPath: path, contents: Data(count: 3_000_000))
        if let identity = FileIdentity.read(path) {
            model.askToTrash(StorageNode(name: "test", path: path, isFolder: false, identity: identity, size: 3_000_000, smallerSize: 0, children: []))
            await pause(1)
            print("confirm:", model.confirmation?.message ?? "none")
            model.confirmation?.action()
            await pause(2)
        }
        print("file still there", FileManager.default.fileExists(atPath: path), "notice:", model.notice?.text ?? "none")

        NSApplication.shared.terminate(nil)
    }
}
#endif
