#if DEBUG
import AppKit
import HeadroomCore
import ServiceManagement
import SwiftUI

/// `HEADROOM_SNAPSHOTS=<folder> .build/debug/HeadroomPanel --panel 900 900` saves a picture of every screen, then quits.
@MainActor
enum DebugSnapshots {
    /// Clicks elsewhere must not end a measurement.
    nonisolated static var keepsOpen: Bool { ["HEADROOM_SNAPSHOTS", "HEADROOM_AWAY"].contains { ProcessInfo.processInfo.environment[$0] != nil } }

    /// Pictures for the README show only made-up data and take no keys from the user.
    nonisolated static var forReadme: Bool { ProcessInfo.processInfo.environment["HEADROOM_README"] != nil }

    /// The home list, the clipboard history and the emoji, over the same colors as the panel.
    private static func readme(_ picker: PickerProcess, _ kind: PickerKind, _ folder: String) async {
        // Without a folder of its own this would add the examples to the real history.
        guard ProcessInfo.processInfo.environment["HEADROOM_SUPPORT"] != nil else { print("set HEADROOM_SUPPORT"); return NSApplication.shared.terminate(nil) }
        if var store = try? SnippetStore(defaults: UserDefaults(suiteName: "headroom-readme")!), store.snippets.isEmpty { for snippet in Example.snippets { try? store.save(snippet) } }
        if kind == .clipboard, let store = try? ClipStore(), (try? store.clips())?.isEmpty == true {
            for (place, text) in Example.clips.enumerated() {
                guard let content = ClipContent([[ClipContent.text: Data(text.utf8)]]) else { continue }
                try? store.add(content, app: text.hasPrefix("http") ? "com.apple.Safari" : "com.apple.Notes", date: Date().addingTimeInterval(Double(place - 20) * 60))
            }
            let icon = URL(filePath: #filePath).appending(path: "../../../docs/images/icon.png").standardized
            if let data = try? Data(contentsOf: icon), let content = ClipContent([[ClipContent.png: data]]) { try? store.add(content, app: "com.apple.Photos") }
        }
        let window = picker.window(kind)
        window.appearance = NSAppearance(named: .darkAqua)
        switch kind {
        case .clipboard: picker.clipboard.open()
        case .emoji: picker.emoji.open(); picker.emoji.search = "party"
        case .apps: picker.apps.open()
        case .snippets: picker.snippets.open()
        case .awake: picker.awake.open()
        case .uninstall:
            picker.uninstall.incoming = ProcessInfo.processInfo.environment["HEADROOM_APP"]
            picker.uninstall.open()
        }
        if let search = ProcessInfo.processInfo.environment["HEADROOM_SEARCH"], kind == .apps { picker.apps.search = search }
        let frame = window.frame.insetBy(dx: -20, dy: -20)
        let backdrop = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.level = .init(NSWindow.Level.popUpMenu.rawValue - 1)
        backdrop.ignoresMouseEvents = true
        backdrop.contentView = NSHostingView(rootView: LinearGradient(colors: readmeColors, startPoint: .topLeading, endPoint: .bottomTrailing))
        backdrop.orderFrontRegardless()
        window.orderFrontRegardless()
        await pause(1.2)
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let top = (NSScreen.screens.first?.frame.maxY ?? 0) - frame.maxY
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
            let image = unsafeBitCast(symbol, to: Capture.self)(CGRect(x: frame.minX, y: top, width: frame.width, height: frame.height), 1, 0, 0)?.takeRetainedValue() {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(kind).png"))
        }
        NSApplication.shared.terminate(nil)
    }

    private static let readmeColors = [Color(red: 0.80, green: 0.52, blue: 0.38), Color(red: 0.42, green: 0.29, blue: 0.30), Color(red: 0.16, green: 0.15, blue: 0.19)]

    static func runIfAsked(_ panel: PanelProcess) {
        guard let folder = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else { return }
        let model = panel.model
        let part = ProcessInfo.processInfo.environment["HEADROOM_PART"]
        setvbuf(stdout, nil, _IONBF, 0)
        Task {
            if part == "timing" { return await timing(panel) }
            if part == "compare" { return await compare() }
            if part == "memory" { return await memory(panel) }
            try? await Task.sleep(for: .seconds(1))
            if part == "actions" { return await actions(panel) }
            if part == "glass" { return await glass(panel, folder) }
            let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -4000, y: 0), size: PanelView.size), styleMask: .borderless, backing: .buffered, defer: false)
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
            if part == "top" {
                await save("top")
                window.appearance = NSAppearance(named: .aqua)
                await save("top-light")
                return NSApplication.shared.terminate(nil)
            }
            if part == "settings" {
                model.screen = .settings
                await save("settings")
                model.picker.recording = .clipboard
                await save("settings-recording")
                return NSApplication.shared.terminate(nil)
            }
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
            model.screen = .cpu
            await save("cpu-measuring")
            await wait { model.cpu != nil }
            try? await Task.sleep(for: .seconds(2))
            await save("cpu")
            print("cpu total", model.cpu ?? -1, "sum of rows", model.groups.reduce(0) { $0 + $1.cpu })
            if let group = model.groups.first(where: { $0.items.count > 1 }) { model.toggleGroup(group.id) }
            await save("cpu-open")
            window.appearance = NSAppearance(named: .aqua)
            await save("cpu-light")
            window.appearance = NSAppearance(named: .darkAqua)
            if part == "cpu" {
                model.screen = .storage
                await wait { model.scan != nil && model.scanProgress == nil }
                await save("storage")
                model.openFolders = [NSHomeDirectory()]
                await save("folder")
                model.screen = .cleanup
                await wait { model.cleanupItems != nil && !model.findingCleanup }
                await save("cleanup")
                window.appearance = NSAppearance(named: .aqua)
                await save("cleanup-light")
                window.appearance = NSAppearance(named: .darkAqua)
                model.screen = .settings
                await save("settings")
                return NSApplication.shared.terminate(nil)
            }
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

    /// Pictures of every page of the welcome window, drawn off the screen so they take no keys from the user.
    /// `HEADROOM_SNAPSHOTS=<folder> .build/debug/HeadroomPanel --welcome`
    static func runIfAsked(_ welcome: WelcomeProcess) -> Bool {
        guard let folder = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else { return false }
        let model = welcome.model, size = WelcomeScreen.size
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: size.width, height: size.height), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: WelcomeScreen(model: model).frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        window.orderFrontRegardless()
        @MainActor func save(_ name: String) async {
            try? await Task.sleep(for: .milliseconds(700))
            guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }
        Task {
            for (look, name) in [(NSAppearance.Name.darkAqua, "dark"), (.aqua, "light")] {
                window.appearance = NSAppearance(named: look)
                model.pretend(allowed: false)
                for page in WelcomeModel.Page.allCases {
                    model.page = page
                    await save("welcome-\(name)-\(page.rawValue)-\(page)")
                }
                model.pretend(allowed: true)
                model.page = .permissions
                await save("welcome-\(name)-2-permissions-allowed")
            }
            NSApplication.shared.terminate(nil)
        }
        return true
    }

    /// `HEADROOM_FIND=<text>` prints what the home list finds for it. It opens no window, so it takes no keys from the user.
    static func findIfAsked() -> Bool {
        guard let search = ProcessInfo.processInfo.environment["HEADROOM_FIND"] else { return false }
        let model = AppsModel()
        model.prepare()
        model.search = search
        for entry in model.entries.prefix(5) { print(entry.title, "|", entry.detail ?? "-", "|", entry.verb, entry.removeVerb ?? "") }
        return true
    }

    /// `HEADROOM_UNINSTALL=<app>` prints what goes with an app. With `HEADROOM_UNINSTALL_NOW` it also moves it to the Trash. It opens no window.
    static func uninstallIfAsked() -> Bool {
        guard let path = ProcessInfo.processInfo.environment["HEADROOM_UNINSTALL"] else { return false }
        setvbuf(stdout, nil, _IONBF, 0)
        let model = UninstallModel()
        func show() {
            print("[\(model.prompt)]", model.commit?.title ?? model.emptyHint)
            for entry in model.entries { print(" ", entry.section ?? "-", "|", entry.title, "|", entry.detail ?? "-", "|", entry.value ?? "-", "|", entry.icon) }
        }
        model.incoming = path
        model.open()
        Task {
            while model.commit == nil { await pause(0.05) }
            show()
            if ProcessInfo.processInfo.environment["HEADROOM_UNINSTALL_NOW"] != nil {
                model.commit?.action()
                while model.isMoving { await pause(0.1) }
                show()
            }
            exit(0)
        }
        NSApplication.shared.run()
        return true
    }

    /// Pictures of a picker. `HEADROOM_SUPPORT=<folder>` uses other data than the real one.
    static func runIfAsked(_ picker: PickerProcess, _ kind: PickerKind) {
        guard let folder = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else { return }
        setvbuf(stdout, nil, _IONBF, 0)
        if forReadme { Task { await readme(picker, kind, folder) }; return }
        let window = picker.window(kind)
        func save(_ name: String) async {
            await pause(0.8)
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
                let image = unsafeBitCast(symbol, to: Capture.self)(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue()
            else { return print(name, "no picture") }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }
        Task {
            for (look, name) in [(NSAppearance.Name.darkAqua, "dark"), (.aqua, "light")] {
                window.appearance = NSAppearance(named: look)
                switch kind {
                case .clipboard:
                    picker.clipboard.open()
                    for place in picker.clipboard.clips.prefix(4).indices {
                        picker.clipboard.select(place)
                        await save("clipboard-\(name)-\(place)")
                    }
                    picker.clipboard.search = "no such thing"
                    await save("clipboard-\(name)-none")
                case .emoji:
                    picker.emoji.open()
                    await save("emoji-\(name)")
                    picker.emoji.search = "happy"
                    picker.emoji.move(rows: 1)
                    await save("emoji-\(name)-search")
                case .uninstall: break
                case .apps, .awake:
                    let model: EntryModel = kind == .apps ? picker.apps : picker.awake
                    model.open()
                    await save("\(kind)-\(name)")
                    for search in kind == .apps ? ["vsc", "awake 2h"] : ["mon-fri 9-17", "while", "what keeps", "options"] {
                        model.search = search
                        await save("\(kind)-\(name)-\(search.prefix(5))")
                    }
                case .snippets:
                    picker.snippets.open()
                    await save("snippets-\(name)")
                    picker.snippets.edit(Snippet(name: "Reply", text: "Hi {cursor},\n\nThanks for the update.\n\nBest regards", keyword: "!reply"))
                    await save("snippets-\(name)-form")
                    picker.snippets.cancel()
                }
            }
            NSApplication.shared.terminate(nil)
        }
    }

    /// `HEADROOM_CHOOSE=<search>` picks the first match, to test what happens then.
    static func chooseIfAsked(_ picker: PickerProcess, _ kind: PickerKind) {
        guard let search = ProcessInfo.processInfo.environment["HEADROOM_CHOOSE"] else { return }
        Task {
            await pause(0.6)
            switch kind {
            case .clipboard: picker.clipboard.search = search; picker.clipboard.chooseSelected(.paste)
            case .emoji: picker.emoji.search = search; picker.emoji.chooseSelected()
            case .snippets: picker.snippets.search = search; picker.snippets.choose()
            case .uninstall: break
            case .apps, .awake:
                let model: EntryModel = kind == .apps ? picker.apps : picker.awake
                model.search = search
                model.run(0)
            }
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
        if ProcessInfo.processInfo.environment["HEADROOM_README"] != nil {
            gradient(readmeColors)
            model.showExample()
            model.screen = .memory
            await save("memory")
            model.screen = .cpu
            await save("cpu")
            model.screen = .storage
            await save("storage")
            model.screen = .cleanup
            await save("clean-up")
            if let item = model.cleanupItems?.first(where: { $0.safety == .finishedWorktree && $0.usedBy == nil }) { model.toggleGroup(item.path) }
            await save("details")
            panel.setAppearance(.aqua)
            gradient([Color(red: 0.97, green: 0.86, blue: 0.76), Color(red: 0.88, green: 0.70, blue: 0.58)])
            model.screen = .memory
            await save("light")
            return NSApplication.shared.terminate(nil)
        }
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
    private static func timing(_ panel: PanelProcess) async {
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
        while panel.model.cpu == nil { try? await Task.sleep(for: .milliseconds(1)) }
        print("process start to CPU numbers", Int((Date().timeIntervalSince1970 - Double(started.tv_sec) - Double(started.tv_usec) / 1e6) * 1000), "ms")
        // From a click on a tab until its content is drawn. The first round loads icons.
        let model = panel.model
        for round in ["first", "second"] {
            for screen in [Screen.settings, .cpu, .memory, .storage, .cleanup, .settings] {
                let start = DispatchTime.now().uptimeNanoseconds
                func passed() -> String { String(format: "%.1f ms", Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
                model.screen = screen
                let set = passed()
                panel.draw()
                let drawn = passed()
                func ready() -> Bool {
                    switch screen {
                    case .cpu: model.cpu != nil && !model.groups.isEmpty
                    case .memory: !model.groups.isEmpty
                    case .storage: model.scan != nil
                    case .cleanup: model.cleanupItems != nil
                    case .settings: true
                    }
                }
                while !ready() { try? await Task.sleep(for: .milliseconds(1)) }
                panel.draw()
                print(round, screen, "model", set, "drawn", drawn, "with content", passed())
                await pause(0.7)
            }
        }
        await time("login item status") { _ = SMAppService.mainApp.status }
        await time("running apps") { _ = NSWorkspace.shared.runningApplications.map { $0.localizedName } }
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
        for screen in [Screen.memory, .cpu, .storage, .cleanup, .settings] {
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
