import Foundation

/// A second checkout of a Git repository, made with `git worktree add`.
/// Removing its folder keeps the branch, so only files that Git does not hold can be lost.
public struct Worktree: Sendable {
    public let path: String
    /// The main checkout.
    public let repository: String
    /// Git's notes about this worktree, inside the repository's `.git/worktrees`.
    let notes: String

    public struct Report: Sendable {
        public let branch: String?
        public let base: String
        /// Files that Git ignores and the main checkout does not have.
        public let onlyHere: [String]
    }

    public enum Verdict: Sendable {
        case finished(Report)
        case keep(String)
    }

    /// Nil unless the folder and the repository point at each other.
    public init?(at path: String) {
        guard let text = Self.read(path + "/.git"), text.hasPrefix("gitdir: ") else { return nil }
        let notes = Self.absolute(String(text.dropFirst(8)), from: path)
        let parts = (notes as NSString).pathComponents
        guard parts.count > 4, parts[parts.count - 2] == "worktrees", parts[parts.count - 3] == ".git",
            let back = Self.read(notes + "/gitdir"),
            let mine = FileIdentity.read(path + "/.git"), FileIdentity.read(Self.absolute(back, from: notes)) == mine
        else { return nil }
        self.path = path
        self.notes = notes
        repository = NSString.path(withComponents: Array(parts.dropLast(3)))
    }

    static func all(of gitFolder: String) -> [Worktree] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: gitFolder + "/worktrees")) ?? []
        return names.sorted().compactMap { name in
            let notes = gitFolder + "/worktrees/" + name
            guard let file = read(notes + "/gitdir") else { return nil }
            return Worktree(at: (absolute(file, from: notes) as NSString).deletingLastPathComponent)
        }
    }

    /// The last commit, checkout or reset here.
    var lastUsed: Date? {
        (try? FileManager.default.attributesOfItem(atPath: notes + "/logs/HEAD"))?[.modificationDate] as? Date
    }

    /// Reads only. Takes up to a second or two.
    public func inspect() -> Verdict {
        let files = FileManager.default
        if files.fileExists(atPath: notes + "/locked") { return .keep("Git has locked this worktree.") }
        let unfinished = ["MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "BISECT_LOG", "rebase-merge", "rebase-apply"]
        if unfinished.contains(where: { files.fileExists(atPath: notes + "/" + $0) }) {
            return .keep("A merge or rebase is not finished in this worktree.")
        }
        guard let status = git("status", "--porcelain=v1", "-z", "--ignored", "--untracked-files=normal") else {
            return .keep("Git could not check this worktree.")
        }
        let entries = status.split(separator: "\0")
        if entries.contains(where: { !$0.hasPrefix("!! ") }) { return .keep("This worktree has uncommitted files.") }

        let branch = git("symbolic-ref", "--quiet", "--short", "HEAD")
        if branch == nil, git("rev-list", "--count", "HEAD", "--not", "--branches", "--remotes", "--tags") != "0" {
            return .keep("This worktree has commits that are on no branch.")
        }
        guard let base = mainBranch() else { return .keep("Headroom found no main branch to compare this worktree with.") }
        guard isMerged(into: base) else { return .keep("This worktree has work that is not merged.") }
        return .finished(Report(branch: branch, base: base, onlyHere: entries.map { String($0.dropFirst(3)) }.filter(existsOnlyHere)))
    }

    private func mainBranch() -> String? {
        if let name = git("symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD") { return name }
        return ["origin/main", "origin/master"].first { git("rev-parse", "--verify", "--quiet", $0) != nil }
    }

    private func isMerged(into base: String) -> Bool {
        if git("merge-base", "--is-ancestor", "HEAD", base) != nil { return true }
        // A squash merge makes new commits. Then merging again must change nothing.
        guard let tree = git("rev-parse", base + "^{tree}"), !tree.isEmpty else { return false }
        return git("merge-tree", "--write-tree", base, "HEAD", writesObjects: true) == tree
    }

    private static let replaceable: Set<String> = [
        "node_modules", ".venv", "venv", ".next", "target", "__pycache__", ".pytest_cache", ".ruff_cache", ".mypy_cache",
        ".turbo", "next-env.d.ts", "tsconfig.tsbuildinfo", ".DS_Store",
    ]

    private func existsOnlyHere(_ entry: String) -> Bool {
        let name = entry.hasSuffix("/") ? String(entry.dropLast()) : entry
        if Self.replaceable.contains((name as NSString).lastPathComponent) { return false }
        let file = path + "/" + name
        let type = (try? FileManager.default.attributesOfItem(atPath: file))?[.type] as? FileAttributeType
        if type == .typeSymbolicLink { return false }
        return type != .typeRegular || !FileManager.default.contentsEqual(atPath: file, andPath: repository + "/" + name)
    }

    // MARK: Running Git

    /// `/usr/bin/git` can open an install window, so use the real programs.
    private static let program = [
        "/opt/homebrew/bin/git", "/usr/local/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git",
        "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
    ].first { FileManager.default.isExecutableFile(atPath: $0) }

    /// The output, or nil when Git reports an error or takes over 20 seconds.
    private func git(_ arguments: String..., writesObjects: Bool = false) -> String? {
        guard let program = Self.program else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = ["-C", path, "-c", "core.fsmonitor=false"] + arguments
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_NO_LAZY_FETCH"] = "1"
        var scratch: URL?
        defer { scratch.map { try? FileManager.default.removeItem(at: $0) } }
        if writesObjects {
            // Keeps the result of the trial merge out of the user's repository.
            let folder = FileManager.default.temporaryDirectory.appending(path: "headroom-git-" + UUID().uuidString)
            guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
            scratch = folder
            environment["GIT_OBJECT_DIRECTORY"] = folder.path
            environment["GIT_ALTERNATE_OBJECT_DIRECTORIES"] = repository + "/.git/objects"
        }
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let limit = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: limit)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        limit.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    private static func read(_ file: String) -> String? {
        // `.git` is a folder in a main checkout, and reading that fails.
        (try? String(contentsOfFile: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func absolute(_ path: String, from folder: String) -> String {
        path.hasPrefix("/") ? path : ((folder + "/" + path) as NSString).standardizingPath
    }
}
