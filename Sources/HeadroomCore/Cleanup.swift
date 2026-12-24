import Foundation

public enum CleanupSafety: String, Codable, Sendable {
    /// A tool rebuilds or downloads this again by itself.
    case rebuildable
    /// A clean Git worktree whose work is in the main branch.
    case finishedWorktree
    /// Installed packages and build files of a project nobody touched for a while.
    case idleProject
    /// The user should look first.
    case review
}

public struct CleanupRule: Sendable {
    let title: String
    /// What happens after removal, in a few words.
    let effect: String
    /// Why nothing of the user's own is lost.
    let proof: String
    /// Relative to the home folder.
    let path: String
    let safety: CleanupSafety
    /// Files here are often APFS clones of files elsewhere, so only private blocks count.
    var sharesFiles = false
    /// Commands that write here. The item is locked while one of them just started.
    var tools: [String] = []
    /// What was looked at to call this safe, beyond open files.
    var checks: [String] = []
    /// Files that would be lost with this item.
    var onlyHere: [String] = []
}

public enum CleanupCatalogue {
    private static let downloads = "These are copies of files from the internet. None of your own work is in here."
    private static let browser = "These are saved copies of web pages. Logins, history and bookmarks are in another folder and stay."
    private static let builds = "A build tool made these files from source code. The code itself stays."
    private static let again = "Downloads again when needed."

    public static let rules: [CleanupRule] = [
        CleanupRule(title: "npm download cache", effect: again, proof: downloads, path: ".npm/_cacache", safety: .rebuildable, tools: ["npm", "npx"]),
        CleanupRule(title: "uv download cache", effect: again, proof: downloads, path: ".cache/uv", safety: .rebuildable, sharesFiles: true, tools: ["uv", "uvx"]),
        CleanupRule(title: "pip download cache", effect: again, proof: downloads, path: "Library/Caches/pip", safety: .rebuildable, tools: ["pip", "pip3"]),
        CleanupRule(title: "Yarn download cache", effect: again, proof: downloads, path: "Library/Caches/Yarn", safety: .rebuildable, tools: ["yarn"]),
        CleanupRule(title: "pnpm cache", effect: again, proof: downloads, path: "Library/Caches/pnpm", safety: .rebuildable, sharesFiles: true, tools: ["pnpm"]),
        CleanupRule(title: "Homebrew downloads", effect: "Your installed tools stay.", proof: downloads, path: "Library/Caches/Homebrew", safety: .rebuildable, tools: ["brew"]),
        CleanupRule(title: "Node build headers", effect: again, proof: downloads, path: "Library/Caches/node-gyp", safety: .rebuildable, tools: ["node-gyp"]),
        CleanupRule(title: "DotSlash tools", effect: again, proof: downloads, path: "Library/Caches/dotslash", safety: .rebuildable),
        CleanupRule(title: "Cargo download cache", effect: again, proof: downloads, path: ".cargo/registry/cache", safety: .rebuildable, tools: ["cargo"]),
        CleanupRule(title: "T3 Code update files", effect: again, proof: "These are installers for T3 Code updates. Your threads are in ~/.t3 and stay.", path: "Library/Caches/t3code-updater", safety: .rebuildable),
        CleanupRule(title: "Chrome cache", effect: "Sites load slower once.", proof: browser, path: "Library/Caches/Google", safety: .rebuildable),
        CleanupRule(title: "Helium cache", effect: "Sites load slower once.", proof: browser, path: "Library/Caches/net.imput.helium", safety: .rebuildable),
        CleanupRule(title: "Go build cache", effect: "The next Go build is slower.", proof: builds, path: "Library/Caches/go-build", safety: .rebuildable, tools: ["go"]),
        CleanupRule(title: "Gradle cache", effect: "The next Android build is slow.", proof: "It holds downloaded libraries and build results. Your code stays.", path: ".gradle/caches", safety: .rebuildable, tools: ["gradle"]),
        CleanupRule(title: "Xcode build files", effect: "The next Xcode build is slower.", proof: builds, path: "Library/Developer/Xcode/DerivedData", safety: .rebuildable),
        CleanupRule(title: "Electron downloads", effect: again, proof: downloads, path: "Library/Caches/electron", safety: .rebuildable),
        CleanupRule(title: "Editor type downloads", effect: again, proof: downloads, path: "Library/Caches/typescript", safety: .rebuildable),
        CleanupRule(title: "Bun compile cache", effect: "Bun makes it again.", proof: builds, path: "Library/Caches/bun", safety: .rebuildable, tools: ["bun", "bunx"]),
        CleanupRule(title: "Chrome update installer", effect: again, proof: "This is a copy of an installer that Chrome's updater downloaded. Chrome itself stays.", path: "Library/Application Support/Google/GoogleUpdater/crx_cache", safety: .rebuildable),
        CleanupRule(title: "Bun download cache", effect: "Frees little, and installs then need more.", proof: downloads + " Your projects share most of these files, so new installs take more space after you remove it.", path: ".bun/install/cache", safety: .review, sharesFiles: true, tools: ["bun", "bunx"]),
        CleanupRule(title: "npx tools", effect: "MCP servers download again.", proof: downloads + " Running MCP servers work from this folder, so quit them first.", path: ".npm/_npx", safety: .review),
        CleanupRule(title: "Playwright browsers", effect: "Tests need \"playwright install\".", proof: downloads + " Browser tests fail until you install the browsers again.", path: "Library/Caches/ms-playwright", safety: .review),
        CleanupRule(title: "Puppeteer browsers", effect: "Scripts need them installed again.", proof: downloads, path: ".cache/puppeteer", safety: .review),
        CleanupRule(title: "Hugging Face models", effect: "Large models download again.", proof: downloads + " Check first if you saved models of your own here.", path: ".cache/huggingface", safety: .review),
        CleanupRule(title: "Codex runtimes", effect: "Codex downloads them again.", proof: downloads, path: ".cache/codex-runtimes", safety: .review),
        CleanupRule(title: "Claude Cowork system", effect: "Downloads again with Cowork.", proof: "This is the virtual machine Claude uses for Cowork. Logins and chats are in other folders and stay.", path: "Library/Application Support/Claude/vm_bundles", safety: .review),
    ]
}

public struct CleanupItem: Codable, Identifiable, Sendable {
    public var id: String { path }
    public let title: String
    public let effect: String
    public let proof: String
    public let path: String
    public let safety: CleanupSafety
    public let identity: FileIdentity
    public let size: UInt64
    public let lastChanged: Date?
    /// The app or tool using this now. The item cannot be cleaned until it quits.
    public let usedBy: String?
    /// What Headroom looked at on this Mac, in plain sentences.
    public let checks: [String]
    /// Files that Git ignores and that exist nowhere else.
    public let onlyHere: [String]

    /// The one button on the first screen takes these: nothing of the user's own is in them, and nothing uses them.
    public var isOneClickSafe: Bool {
        guard usedBy == nil, onlyHere.isEmpty else { return false }
        return safety == .rebuildable || safety == .finishedWorktree
    }
}

public struct RunningApp: Sendable {
    public let name: String
    public let bundleID: String
    public init(name: String, bundleID: String) {
        self.name = name
        self.bundleID = bundleID
    }

    /// Cache folders are named after the bundle id, the app, or the vendor ("Google").
    public func owns(cacheFolder: String) -> Bool {
        let folder = cacheFolder.lowercased()
        let id = bundleID.lowercased()
        if folder == name.lowercased() || folder == id { return true }
        if folder.hasPrefix(id + ".") || id.hasPrefix(folder + ".") { return true }
        let vendor = id.split(separator: ".").dropFirst().first.map(String.init)
        return id.split(separator: ".").count > 2 && folder == vendor
    }
}

/// When each item was moved to the Trash before, read from the app's own log.
public struct CleanupHistory: Sendable {
    private var dates: [String: [Date]] = [:]

    public init(log: URL) {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return }
        for line in text.split(separator: "\n") {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 2, let date = try? Date(String(columns[0]), strategy: .iso8601) else { continue }
            dates[String(columns[1]), default: []].append(date)
        }
    }

    /// Oldest first.
    public func removals(of path: String) -> [Date] { (dates[path] ?? []).sorted() }
}

public struct CleanupFinder: Sendable {
    let home: String
    let ownBundleID: String
    let includeDownloads: Bool
    let minimum: UInt64
    /// Turns a folder named after a bundle id into the app's name.
    let appName: @Sendable (String) -> String?

    public static let idleDays = 30

    public init(
        home: String = NSHomeDirectory(), ownBundleID: String, includeDownloads: Bool, minimum: UInt64 = 10_000_000,
        appName: @escaping @Sendable (String) -> String? = { _ in nil }
    ) {
        self.appName = appName
        self.home = home
        self.ownBundleID = ownBundleID
        self.includeDownloads = includeDownloads
        self.minimum = minimum
    }

    public func find(running: [RunningApp], usage: PathUsage) async -> [CleanupItem] {
        let rules = CleanupCatalogue.rules + otherCaches() + logs() + installers() + (await projects())
        let present = rules.compactMap { rule in
            FileIdentity.read(home + "/" + rule.path).map { (rule: rule, path: home + "/" + rule.path, identity: $0) }
        }
        let measures = await StorageScanner.measure(present.map { ($0.path, $0.rule.sharesFiles) })
        return zip(present, measures).compactMap { item, measure in
            guard measure.size >= minimum else { return nil }
            let rule = item.rule
            let folder = (item.path as NSString).lastPathComponent
            let owner = rule.path.hasPrefix("Library/Caches/") ? running.first { $0.owns(cacheFolder: folder) }?.name : nil
            let user = owner ?? usage.blocker(of: item.path)
            var checks = rule.checks
            if user == nil {
                checks.append("No program of yours has it open")
                if let tool = rule.tools.first { checks.append("\(tool) did not start in the last 5 minutes") }
            }
            return CleanupItem(
                title: rule.title, effect: rule.effect, proof: rule.proof, path: item.path, safety: rule.safety,
                identity: item.identity, size: measure.size, lastChanged: measure.lastChanged.map { min($0, Date()) },
                usedBy: user, checks: checks, onlyHere: rule.onlyHere)
        }
        .sorted { $0.size > $1.size }
    }

    private func otherCaches() -> [CleanupRule] {
        let known = Set(CleanupCatalogue.rules.map { $0.path.lowercased() })
        return names(in: "Library/Caches").compactMap { name in
            let path = "Library/Caches/" + name
            let lower = name.lowercased()
            if known.contains(path.lowercased()) || lower.hasPrefix("com.apple.") || lower == ownBundleID.lowercased() { return nil }
            return CleanupRule(
                title: "\(appName(name) ?? name) cache", effect: "The app rebuilds it.",
                proof: "Apps should keep only replaceable files in the Caches folder. Headroom does not know this app, so it cannot promise that.",
                path: path, safety: .review)
        }
    }

    private func logs() -> [CleanupRule] {
        names(in: "Library/Logs").map {
            CleanupRule(
                title: "\(appName($0) ?? $0) logs", effect: "Only useful when fixing a problem.",
                proof: "These are reports the app wrote about itself. The app works without them.",
                path: "Library/Logs/" + $0, safety: .review)
        }
    }

    private func installers() -> [CleanupRule] {
        guard includeDownloads else { return [] }
        return names(in: "Downloads")
            .filter { ["dmg", "pkg", "iso", "xip"].contains(($0 as NSString).pathExtension.lowercased()) }
            .map {
                CleanupRule(
                    title: $0, effect: "Not needed after installing.",
                    proof: "This is an installer. Check that the app is installed, or that you can download it again.",
                    path: "Downloads/" + $0, safety: .review)
            }
    }

    // MARK: Projects and worktrees

    /// Folders a project can recreate, and the files that must be there to prove it.
    private static let replaceable: [(name: String, evidence: [String], kind: String, effect: String)] = [
        ("node_modules", ["package.json"], "packages", "Run your install command again."),
        (".venv", ["pyproject.toml", "requirements.txt"], "Python packages", "Create the venv again."),
        ("venv", ["pyproject.toml", "requirements.txt"], "Python packages", "Create the venv again."),
        (".next", ["package.json"], "build files", "The next start is slower."),
        ("target", ["Cargo.toml"], "build files", "The next build is slower."),
    ]
    private static let notProjects: Set<String> = [
        "applications", "desktop", "documents", "downloads", "library", "movies", "music", "pictures", "public",
    ]

    private func projects() async -> [CleanupRule] {
        let volume = FileIdentity.read(home)?.device
        let names = Self.replaceable.map(\.name)
        var folders: [String] = []
        for top in self.names(in: "") where !Self.notProjects.contains(top.lowercased()) {
            let root = home + "/" + top
            guard FileIdentity.read(root)?.device == volume else { continue }
            folders += StorageScanner.findFolders(named: names + [".git"], in: root, depth: 6)
        }
        let isRepository = { (path: String) in path.hasSuffix("/.git") }
        return await finishedWorktrees(in: folders.filter(isRepository)) + idleProjects(folders.filter { !isRepository($0) }, names)
    }

    /// A worktree somebody just made has no work of its own yet and looks merged, so leave new ones alone.
    private static let quietHours = 12.0

    private func finishedWorktrees(in repositories: [String]) async -> [CleanupRule] {
        let quiet = Date().addingTimeInterval(-Self.quietHours * 3600)
        var waiting = repositories.flatMap(Worktree.all).filter { $0.path.hasPrefix(home + "/") && ($0.lastUsed ?? .now) < quiet }
        return await withTaskGroup(of: CleanupRule?.self) { group in
            // Git reads a whole checkout, so only three at a time.
            for _ in 0..<min(3, waiting.count) {
                let next = waiting.removeLast()
                group.addTask { rule(for: next) }
            }
            var rules: [CleanupRule] = []
            for await rule in group {
                if let rule { rules.append(rule) }
                if let next = waiting.popLast() { group.addTask { self.rule(for: next) } }
            }
            return rules
        }
    }

    private func rule(for worktree: Worktree) -> CleanupRule? {
        guard case .finished(let report) = worktree.inspect() else { return nil }
        let repository = (worktree.repository as NSString).lastPathComponent
        let kept = report.branch.map { "The branch \($0) stays in \(repository)." } ?? "Its commits stay in \(repository)."
        return CleanupRule(
            title: report.branch ?? (worktree.path as NSString).lastPathComponent,
            effect: report.onlyHere.isEmpty ? "\"git worktree add\" makes it again." : "Has files that are not in Git.",
            proof: "This is an extra working copy of \(repository), made for one task. \(kept)",
            path: String(worktree.path.dropFirst(home.count + 1)), safety: .finishedWorktree, sharesFiles: true,
            checks: ["Its work is already in \(report.base)", "No uncommitted files", "No commit or checkout for \(Int(Self.quietHours)) hours"],
            onlyHere: report.onlyHere)
    }

    private func idleProjects(_ folders: [String], _ names: [String]) async -> [CleanupRule] {
        let limit = Date().addingTimeInterval(-Double(Self.idleDays) * 86_400)
        let found = folders.map { path in
            let parent = (path as NSString).deletingLastPathComponent
            return (path: path, project: repository(of: parent) ?? parent)
        }
        let changes = await lastChanges(of: Set(found.map(\.project)).sorted(), skipping: names)
        return found.compactMap { path, project in
            let parent = (path as NSString).deletingLastPathComponent
            guard let changed = changes[project], changed < limit,
                let kind = Self.replaceable.first(where: { $0.name == (path as NSString).lastPathComponent }),
                let evidence = kind.evidence.first(where: { FileIdentity.read(parent + "/" + $0) != nil })
            else { return nil }
            let label = String(parent.dropFirst((project as NSString).deletingLastPathComponent.count + 1))
            return CleanupRule(
                title: "\(label) \(kind.kind)", effect: kind.effect,
                proof: "A tool made these files from \(evidence) and can make them again. Your code stays.",
                path: String(path.dropFirst(home.count + 1)), safety: .idleProject, sharesFiles: true,
                checks: ["\(evidence) is still in the project", "No file or commit changed since \(changed.formatted(date: .abbreviated, time: .omitted))"])
        }
    }

    private func repository(of folder: String) -> String? {
        var current = folder
        while current.count > home.count {
            if FileIdentity.read(current + "/.git") != nil { return current }
            current = (current as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// The newest edited file or commit of each project, without the folders that tools write.
    private func lastChanges(of projects: [String], skipping names: [String]) async -> [String: Date] {
        let files = await StorageScanner.measure(projects.map { ($0, false) }, skipping: names + [".git"])
        let commits = await StorageScanner.measure(projects.map { ($0 + "/.git/logs/HEAD", false) })
        var changes: [String: Date] = [:]
        for (index, project) in projects.enumerated() {
            changes[project] = [files[index].lastChanged, commits[index].lastChanged].compactMap(\.self).max()
        }
        return changes
    }

    private func names(in folder: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home + "/" + folder)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted()
    }
}
