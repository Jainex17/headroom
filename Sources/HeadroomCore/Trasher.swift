import Foundation

public struct TrashRequest: Sendable {
    public let path: String
    public let identity: FileIdentity
    public init(path: String, identity: FileIdentity) {
        self.path = path
        self.identity = identity
    }
}

public struct TrashOutcome: Sendable {
    public struct Failure: Sendable {
        public let path: String
        public let reason: String
    }
    public var moved: [String] = []
    public var failures: [Failure] = []
}

/// Moves items to the Trash. Nothing in this app deletes a file directly.
public struct Trasher: Sendable {
    public typealias Move = @Sendable (URL) throws -> URL?
    let pathGuard: PathGuard
    let log: URL?
    let move: Move

    public init(pathGuard: PathGuard = PathGuard(), log: URL? = nil, move: @escaping Move = Trasher.moveToTrash) {
        self.pathGuard = pathGuard
        self.log = log
        self.move = move
    }

    /// Where the app notes what it moved.
    public static var standardLog: URL { SupportFolder.url.appending(path: "trash-log.tsv") }

    public static let moveToTrash: Move = { url in
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return result as URL?
    }

    public func reasonNotToTrash(_ request: TrashRequest, usage: PathUsage) -> String? {
        if case .refused(let reason) = pathGuard.check(request.path) { return reason }
        guard FileIdentity.read(request.path) == request.identity else {
            return "This item changed since the scan. Scan again first."
        }
        if let user = usage.blocker(of: request.path) { return "\(user) is using it now." }
        // Someone may have worked in it since the list was made.
        if let worktree = Worktree(at: request.path), case .keep(let reason) = worktree.inspect() { return reason }
        return nil
    }

    public func trash(_ requests: [TrashRequest]) -> TrashOutcome {
        let usage = PathUsage.read()
        var outcome = TrashOutcome()
        for request in requests {
            if let reason = reasonNotToTrash(request, usage: usage) {
                outcome.failures.append(.init(path: request.path, reason: reason))
                continue
            }
            do {
                let destination = try move(URL(fileURLWithPath: request.path))
                outcome.moved.append(request.path)
                record(from: request.path, to: destination?.path)
            } catch {
                outcome.failures.append(.init(path: request.path, reason: error.localizedDescription))
            }
        }
        return outcome
    }

    /// Finder sometimes loses "Put Back" for items other apps trashed, so keep the original paths.
    private func record(from path: String, to destination: String?) {
        guard let log else { return }
        let line = "\(Date().ISO8601Format())\t\(path)\t\(destination ?? "")\n"
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: log) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: log)
        }
    }
}

/// Finder owns the Trash, so counting and emptying it goes through Finder.
public enum FinderTrash {
    public enum Failure: Error, Equatable {
        case notPermitted
        case other(String)
    }

    public static func count() async throws -> Int {
        Int(try await run("tell application \"Finder\" to count items of trash")) ?? 0
    }

    public static func empty() async throws {
        // Finder reports an error when the Trash is already empty.
        if try await count() == 0 { return }
        _ = try await run("with timeout of 3600 seconds\ntell application \"Finder\" to empty trash\nend timeout")
    }

    private static func run(_ script: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let output = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script]
                process.standardOutput = output
                process.standardError = output
                do { try process.run() } catch {
                    continuation.resume(throwing: Failure.other(error.localizedDescription))
                    return
                }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if process.terminationStatus == 0 {
                    continuation.resume(returning: text)
                } else {
                    continuation.resume(throwing: text.contains("-1743") ? Failure.notPermitted : Failure.other(text))
                }
            }
        }
    }
}
