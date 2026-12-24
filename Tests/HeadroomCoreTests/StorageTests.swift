import Foundation
import Testing
@testable import HeadroomCore

@Suite struct ScannerTests {
    func scan(_ home: TempHome, skipping: Set<String> = [], minimum: UInt64 = 1) async -> ScanResult {
        await StorageScanner.scan(roots: [ScanRoot(title: "Home", path: home.path)], skipping: skipping, listFrom: minimum)!
    }

    @Test func totalMatchesDuWithHardLinksAndSymlinks() async throws {
        let home = TempHome()
        let big = home.file("a/big.bin", kilobytes: 900)
        home.file("a/b/c/deep.bin", kilobytes: 300)
        home.file("small.txt")
        try FileManager.default.linkItem(atPath: big, toPath: home.path + "/link.bin")
        try FileManager.default.createSymbolicLink(atPath: home.path + "/usr", withDestinationPath: "/usr")
        let expected = UInt64(shell("du -sk '\(home.path)' | cut -f1"))! * 1024
        #expect(await scan(home).total == expected)
    }

    @Test func smallItemsAreFoldedButStillCounted() async {
        let home = TempHome()
        home.file("big.bin", kilobytes: 500)
        for index in 0..<20 { home.file("many/\(index).txt") }
        let all = await scan(home)
        let folded = await scan(home, minimum: 200_000)
        #expect(folded.total == all.total)
        #expect(folded.roots[0].children.map(\.name) == ["big.bin"])
        #expect(folded.roots[0].smallerSize >= 80 * 1024)
    }

    @Test func skippedFolderIsReportedAndNotRead() async {
        let home = TempHome()
        home.file("Documents/secret.bin", kilobytes: 800)
        home.file("other.bin", kilobytes: 100)
        let result = await scan(home, skipping: [home.path + "/Documents"])
        #expect(result.skipped == [home.path + "/Documents"])
        #expect(result.node(at: home.path + "/Documents/secret.bin") == nil)
        #expect(result.node(at: home.path + "/other.bin") != nil)
    }

    @Test func unreadableFolderDoesNotStopTheScan() async {
        let home = TempHome()
        home.file("locked/x.bin")
        home.file("open/deep/y.bin", kilobytes: 200)
        chmod(home.path + "/locked", 0)
        let result = await scan(home)
        chmod(home.path + "/locked", 0o755)
        #expect(result.unreadable == 1)
        #expect(result.node(at: home.path + "/open/deep/y.bin") != nil)
    }

    @Test func cancelledScanReturnsNothing() async {
        let home = TempHome()
        home.file("x")
        let control = ScanControl()
        control.cancel()
        #expect(await StorageScanner.scan(roots: [ScanRoot(title: "Home", path: home.path)], control: control) == nil)
    }

    @Test func removingAnItemReducesEveryParent() async {
        let home = TempHome()
        home.file("a/b/x.bin", kilobytes: 400)
        home.file("a/keep.bin", kilobytes: 100)
        var result = await scan(home)
        let before = result.total
        let folderBefore = result.node(at: home.path + "/a")!.size
        let removed = result.remove(home.path + "/a/b")
        #expect(removed >= 400 * 1024)
        #expect(result.total == before - removed)
        #expect(result.node(at: home.path + "/a")!.size == folderBefore - removed)
        #expect(result.node(at: home.path + "/a/b") == nil)
    }

    /// Many threads add to the same parents here, so a lost update would show as a wrong total.
    @Test func manyFoldersAddUpExactly() async throws {
        let home = TempHome()
        _ = shell("""
        cd '\(home.path)' && for a in $(seq 40); do for b in $(seq 12); do mkdir -p "w/$a/$b/x/y/z"; \
        echo hi > "w/$a/$b/f"; echo hi > "w/$a/$b/x/y/z/g"; done; done
        """)
        for index in 0..<12 { home.file("w/\(index + 1)/3/x/y/big.bin", kilobytes: 80) }
        let expected = try #require(UInt64(shell("du -skx '\(home.path)' | cut -f1"))) * 1024
        for _ in 0..<15 {
            let result = await scan(home, minimum: 50_000)
            #expect(result.total == expected)
            #expect(result.unreadable == 0)
            #expect(result.node(at: home.path + "/w/12/3/x/y/big.bin") != nil)
        }
    }

    @Test func scannedItemsPassTheIdentityCheck() async throws {
        let home = TempHome()
        let file = home.file("a/b/data.bin", kilobytes: 100)
        let result = await scan(home, minimum: 1000)
        #expect(result.node(at: file)?.identity == FileIdentity.read(file))
        #expect(result.node(at: home.path + "/a/b")?.identity == FileIdentity.read(home.path + "/a/b"))
        #expect(result.roots.first?.identity == FileIdentity.read(home.path))
    }

    @Test func measuresManyItemsInOrder() async {
        let home = TempHome()
        let sizes = (1...30).map { $0 * 8 }
        for size in sizes { home.file("m/\(size)/sub/data", kilobytes: size) }
        let file = home.file("single", kilobytes: 40)
        let items = sizes.map { (home.path + "/m/\($0)", $0 % 16 == 0) } + [(file, true), (home.path + "/missing", true)]
        let measures = await StorageScanner.measure(items)
        #expect(measures.map(\.size) == sizes.map { UInt64($0) * 1024 } + [40 * 1024, 0])
        #expect(measures.last?.lastChanged == nil)
    }

    @Test func clonesAreCountedOnce() async throws {
        let home = TempHome()
        let original = home.file("a/data.bin", kilobytes: 1000)
        try FileManager.default.createDirectory(atPath: home.path + "/b", withIntermediateDirectories: true)
        #expect(clonefile(original, home.path + "/b/clone.bin", 0) == 0)
        home.file("b/own.bin", kilobytes: 1000)
        let result = try #require(await StorageScanner.scan(roots: [ScanRoot(title: "Home", path: home.path)]))
        #expect(result.total >= 2000 * 1024)
        #expect(result.total < 2200 * 1024)
    }

    @Test func clonesAndOutsideHardLinksDoNotCountAsFreeable() async throws {
        let home = TempHome()
        let original = home.file("project/data.bin", kilobytes: 1000)
        let linked = home.file("project/linked.bin", kilobytes: 1000)
        home.file("cache/own.bin", kilobytes: 1000)
        #expect(clonefile(original, home.path + "/cache/clone.bin", 0) == 0)
        try FileManager.default.linkItem(atPath: linked, toPath: home.path + "/cache/linked.bin")
        let size = await StorageScanner.freeableSize(home.path + "/cache")
        #expect(size >= 1000 * 1024)
        #expect(size < 1200 * 1024)
    }
}

/// A quick scan must give the same answer as reading everything.
@Suite(.serialized) struct QuickScanTests {
    let home = TempHome()
    let other = TempHome()
    var index: URL { URL(fileURLWithPath: other.path + "/index") }

    func scan(_ kind: ScanKind, skipping: Set<String> = []) async -> ScanResult? {
        let result = await StorageScanner.scan(
            roots: [ScanRoot(title: "Home", path: home.path)], skipping: skipping, listFrom: 20_000, kind: kind, index: index)
        // The index is saved after the result is returned.
        try? await Task.sleep(for: .milliseconds(150))
        return result
    }

    /// Path, size and file id of everything listed.
    func lines(_ result: ScanResult?) -> [String] {
        func walk(_ node: StorageNode) -> [String] {
            ["\(node.path) \(node.size) \(node.smallerSize) \(node.identity.inode)"] + node.children.flatMap(walk)
        }
        return (result?.roots ?? []).flatMap(walk).sorted()
    }

    /// A full scan that leaves the saved index alone.
    func expected() async -> [String] {
        lines(await StorageScanner.scan(roots: [ScanRoot(title: "Home", path: home.path)], listFrom: 20_000))
    }

    func fill() {
        for a in 0..<6 { for b in 0..<4 { home.file("p\(a)/q\(b)/small", kilobytes: 8); home.file("p\(a)/q\(b)/r/large", kilobytes: 80) } }
    }

    @Test func seesEveryKindOfChange() async throws {
        fill()
        #expect(await scan(.full)?.changedFolders == nil)
        let path = home.path
        home.file("p0/q0/new", kilobytes: 100)
        home.file("p0/fresh/a/b/c/deep", kilobytes: 60)
        home.file("p1/q1/r/large", kilobytes: 200)
        _ = shell("""
        cd '\(path)' && rm -r p2/q2 && rm p2/q3/r/large && mv p3/q0 p3/renamed && mv p3/q1 p4/moved \
        && rm -r p4/q2 && mkdir -p p4/q2/r && echo hi > p4/q2/r/other && cp -c p5/q0/r/large p5/q1/clone \
        && mkdir 'p5/Überraschung' && head -c 90000 /dev/urandom > 'p5/Überraschung/x'
        """)
        try await Task.sleep(for: .seconds(1))
        let quick = await scan(.quick)
        #expect((quick?.changedFolders ?? 0) > 0)
        #expect(lines(quick) == (await expected()))

        // The saved index must be right too, for the next quick scan.
        home.file("p5/Überraschung/y", kilobytes: 120)
        home.file("p3/renamed/r/more", kilobytes: 90)
        try await Task.sleep(for: .seconds(1))
        #expect(lines(await scan(.quick)) == (await expected()))
    }

    @Test func changesDuringManyScansAreNeverLost() async throws {
        fill()
        _ = await scan(.full)
        for round in 0..<12 {
            // No pause, so some of these are still on their way when the log is read.
            home.file("p\(round % 6)/q1/round\(round)", kilobytes: 40)
            home.file("late\(round)/x/y", kilobytes: 40)
            #expect(await scan(.quick) != nil)
        }
        try await Task.sleep(for: .seconds(1))
        #expect(lines(await scan(.quick)) == (await expected()))
    }

    @Test func seesAFileThatGrowsWhileOpen() async throws {
        let file = home.file("db/state.sqlite", kilobytes: 40)
        _ = await scan(.full)
        try await Task.sleep(for: .seconds(1))
        _ = await scan(.quick)
        let handle = try #require(FileHandle(forWritingAtPath: file))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((0..<400_000).map { _ in UInt8.random(in: .min ... .max) }))
        try handle.synchronize()
        let quick = await scan(.quick)
        #expect(lines(quick) == (await expected()))
        try handle.close()
    }

    @Test func needsAGoodIndexMadeTheSameWay() async throws {
        fill()
        #expect(await scan(.quick) == nil)
        _ = await scan(.full)
        #expect(await scan(.quick, skipping: [home.path + "/p0"]) == nil)
        #expect(await scan(.quick) != nil)
        let good = try Data(contentsOf: index)
        for length in stride(from: 0, to: good.count, by: max(1, good.count / 60)) {
            try good.prefix(length).write(to: index)
            #expect(await StorageScanner.scan(roots: [ScanRoot(title: "Home", path: home.path)], listFrom: 20_000, kind: .quick, index: index) == nil)
        }
        // Falls back to a full scan and repairs the index.
        let repaired = await scan(.quickOrFull)
        #expect(repaired?.changedFolders == nil)
        #expect(lines(repaired) == (await expected()))
        #expect(await scan(.quick) != nil)
    }

    @Test func damagedBytesNeverCrash() async throws {
        fill()
        _ = await scan(.full)
        let good = try Data(contentsOf: index)
        for _ in 0..<150 {
            var bad = good
            for _ in 0..<3 { bad[Int.random(in: 0..<bad.count)] = .random(in: .min ... .max) }
            try bad.write(to: index)
            _ = await StorageScanner.scan(roots: [ScanRoot(title: "Home", path: home.path)], listFrom: 20_000, kind: .quick, index: index)
        }
    }
}

@Suite struct PathGuardTests {
    func isAllowed(_ home: TempHome, _ relative: String, create: Bool = true) -> Bool {
        if create { home.file(relative + "/x") }
        return PathGuard(home: home.path, ownBundle: "/Applications/Headroom.app").check(home.path + "/" + relative) == .allowed
    }

    @Test(arguments: [
        "Library", "Library/Caches", "Library/Application Support/Zed", "Library/Group Containers/dev.orbstack",
        "Library/Keychains/login", "Library/Mail/V10", "Library/Messages/Attachments", "Library/Mobile Documents/com~apple",
        "Library/Caches/com.apple.Safari", "Library/Developer/Xcode", "library/preferences/x",
        ".ssh", ".claude", ".claude/projects", ".npm", ".t3/userdata",
        "Documents", "Downloads", "Desktop", "Pictures", "Pictures/Photos Library.photoslibrary",
        "Pictures/Photos Library.photoslibrary/originals", "projects/app/.git", "projects/app/.git/objects",
    ])
    func refuses(_ relative: String) {
        #expect(!isAllowed(TempHome(), relative))
    }

    @Test(arguments: [
        "Library/Caches/Google", "Library/Caches/Google/Chrome", "Library/Logs/Zoom", ".npm/_cacache", ".npm/_npx", ".cache/uv",
        "Library/Developer/Xcode/DerivedData", "Library/Developer/Xcode/DerivedData/App-abc",
        "Documents/old", "Downloads/setup.dmg", "projects/app/node_modules", "projects",
    ])
    func allows(_ relative: String) {
        #expect(isAllowed(TempHome(), relative))
    }

    @Test func refusesHomeItselfAndPathsOutside() {
        let home = TempHome()
        let guardian = PathGuard(home: home.path, ownBundle: "/Applications/Headroom.app")
        for path in [home.path, home.path + "/", "/", "/usr/bin", "/System", "/Library/Fonts", "/Applications", "relative", home.path + "/../x"] {
            #expect(guardian.check(path) != .allowed, "\(path)")
        }
    }

    @Test func refusesSiblingWithTheSamePrefix() {
        let home = TempHome()
        let sibling = home.path + "2"
        try! FileManager.default.createDirectory(atPath: sibling + "/x", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: sibling) }
        #expect(PathGuard(home: home.path).check(sibling + "/x") != .allowed)
    }

    @Test func followsLinksInTheParentPath() throws {
        let home = TempHome()
        home.file(".ssh/id_ed25519")
        home.file("projects/x")
        try FileManager.default.createSymbolicLink(atPath: home.path + "/projects/shortcut", withDestinationPath: home.path + "/.ssh")
        let guardian = PathGuard(home: home.path)
        #expect(guardian.check(home.path + "/projects/shortcut/id_ed25519") != .allowed)
        #expect(guardian.check(home.path + "/projects/shortcut") == .allowed)
    }
}

@Suite struct TrasherTests {
    let home = TempHome()

    func trasher(log: URL? = nil) -> Trasher {
        let bin = home.path + "/bin"
        try! FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        return Trasher(pathGuard: PathGuard(home: home.path), log: log) { url in
            let target = URL(fileURLWithPath: bin + "/" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
    }

    @Test func movesTheItemAndLogsWhereItWas() throws {
        let path = home.file("projects/old/data")
        let log = URL(fileURLWithPath: home.path + "/log/trash.tsv")
        let outcome = trasher(log: log).trash([TrashRequest(path: path, identity: FileIdentity.read(path)!)])
        #expect(outcome.moved == [path])
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(try String(contentsOf: log, encoding: .utf8).contains(path))
    }

    @Test func refusesAnItemReplacedSinceTheScan() {
        let path = home.file("projects/data")
        let old = FileIdentity.read(path)!
        // Keep the first file alive so its inode cannot be reused.
        rename(path, path + ".kept")
        home.file("projects/data")
        let outcome = trasher().trash([TrashRequest(path: path, identity: old)])
        #expect(outcome.moved.isEmpty)
        #expect(FileManager.default.fileExists(atPath: path))
    }

    @Test func refusesAFolderAProcessWorksIn() throws {
        home.file("projects/live/data")
        let folder = home.path + "/projects/live"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        try process.run()
        defer { process.terminate() }
        let request = TrashRequest(path: folder, identity: FileIdentity.read(folder)!)
        let outcome = trasher().trash([request])
        #expect(outcome.failures.first?.reason.contains("sleep") == true)
        #expect(FileManager.default.fileExists(atPath: folder))
    }

    @Test func refusesAFileAProcessHoldsOpen() throws {
        let path = home.file("projects/db/state.sqlite")
        let folder = home.path + "/projects/db"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        process.standardInput = FileHandle(forReadingAtPath: path)
        try process.run()
        defer { process.terminate() }
        let outcome = trasher().trash([TrashRequest(path: folder, identity: FileIdentity.read(folder)!)])
        #expect(outcome.moved.isEmpty)
    }

    @Test func oneRefusedItemDoesNotStopTheOthers() {
        let good = home.file("projects/a")
        let bad = home.file(".ssh/key")
        let outcome = trasher().trash([bad, good].map { TrashRequest(path: $0, identity: FileIdentity.read($0)!) })
        #expect(outcome.moved == [good])
        #expect(outcome.failures.map(\.path) == [bad])
    }
}

@Suite struct CleanupTests {
    func find(_ home: TempHome, running: [RunningApp] = [], downloads: Bool = true) async -> [CleanupItem] {
        await CleanupFinder(home: home.path, ownBundleID: "dev.headroom.menubar", includeDownloads: downloads, minimum: 1)
            .find(running: running, usage: PathUsage.read())
    }

    @Test func sortsItemsBySafety() async {
        let home = TempHome()
        home.file(".npm/_cacache/x")
        home.file(".npm/_npx/x")
        home.file("Library/Caches/ms-playwright/x")
        home.file("Library/Caches/SomeApp/x")
        home.file("Library/Logs/SomeApp/x")
        home.file("Downloads/tool.dmg")
        home.file("Downloads/thesis.pdf")
        let items = await find(home)
        #expect(items.count == 6)
        #expect(items.filter { $0.safety == .rebuildable }.map(\.title) == ["npm download cache"])
        #expect(items.filter(\.isOneClickSafe).allSatisfy { $0.title == "npm download cache" })
    }

    @Test func leavesOutAppleAndOwnCaches() async {
        let home = TempHome()
        home.file("Library/Caches/com.apple.Safari/x")
        home.file("Library/Caches/dev.headroom.menubar/x")
        #expect(await find(home).isEmpty)
    }

    @Test func cacheOfARunningAppIsBlocked() async {
        let home = TempHome()
        home.file("Library/Caches/Google/x")
        let items = await find(home, running: [RunningApp(name: "Google Chrome", bundleID: "com.google.Chrome")])
        #expect(items.first?.usedBy == "Google Chrome")
        #expect(items.first?.isOneClickSafe == false)
        #expect(items.first?.checks.isEmpty == true)
    }

    private func age(_ path: String, days: Double) {
        try! FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-days * 86_400)], ofItemAtPath: path)
    }

    @Test func showsWhenTheNewestFileChanged() async throws {
        let home = TempHome()
        age(home.file(".npm/_cacache/old"), days: 50)
        age(home.file(".npm/_cacache/a/b/newer"), days: 3)
        let changed = try #require(await find(home).first?.lastChanged)
        #expect(abs(changed.timeIntervalSinceNow + 3 * 86_400) < 60)
    }

    @Test func offersPackagesOnlyOfIdleProjects() async {
        let home = TempHome()
        for (project, days) in [("idle", 40.0), ("active", 2.0)] {
            age(home.file("projects/\(project)/package.json"), days: days)
            age(home.file("projects/\(project)/.git/logs/HEAD"), days: 40)
            // Installing packages yesterday does not make a project active.
            age(home.file("projects/\(project)/node_modules/x/index.js"), days: 1)
        }
        // No package.json, so nothing proves these files can be installed again.
        age(home.file("projects/unknown/node_modules/x.js"), days: 90)
        let items = await find(home)
        #expect(items.map(\.title) == ["idle packages"])
        #expect(items.first?.safety == .idleProject)
    }

    @Test func aRecentCommitKeepsAProjectActive() async {
        let home = TempHome()
        age(home.file("work/app/package.json"), days: 90)
        age(home.file("work/app/.git/logs/HEAD"), days: 1)
        age(home.file("work/app/node_modules/x.js"), days: 90)
        #expect(await find(home).isEmpty)
    }

    @Test func historyReadsTheTrashLog() throws {
        let home = TempHome()
        let log = URL(fileURLWithPath: home.path + "/log.tsv")
        try "2026-12-22T09:30:00Z\t/a\t\nbroken\n2026-12-04T09:00:00Z\t/a\t/b\n".write(to: log, atomically: true, encoding: .utf8)
        let history = CleanupHistory(log: log)
        #expect(history.removals(of: "/a").count == 2)
        #expect(history.removals(of: "/a").last == (try Date("2026-12-22T09:30:00Z", strategy: .iso8601)))
        #expect(history.removals(of: "/c").isEmpty)
    }

    @Test func downloadsAreOnlyReadWithPermission() async {
        let home = TempHome()
        home.file("Downloads/tool.dmg")
        #expect(await find(home, downloads: false).isEmpty)
    }

    @Test func everyCleanupItemPassesTheGuard() async {
        let home = TempHome()
        for rule in CleanupCatalogue.rules { home.file(rule.path + "/x") }
        home.file("Library/Caches/SomeApp/x")
        home.file("Library/Logs/SomeApp/x")
        home.file("Downloads/tool.dmg")
        let guardian = PathGuard(home: home.path)
        let items = await find(home)
        #expect(items.count == CleanupCatalogue.rules.count + 3)
        for item in items { #expect(guardian.check(item.path) == .allowed, "\(item.path)") }
    }
}
