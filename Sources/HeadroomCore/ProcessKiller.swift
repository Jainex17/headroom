import AppKit
import Darwin

public enum QuitResult: Equatable, Sendable {
    case sent
    case alreadyGone
    case refused
    case failed(String)
}

public enum ProcessKiller {
    public static func quit(_ item: ProcessItem, force: Bool) -> QuitResult {
        guard item.canQuit else { return .refused }
        // Same pid with another start time is a different process.
        guard let usage = ProcessTable.usage(item.id.pid), usage.ri_proc_start_abstime == item.id.start else {
            return .alreadyGone
        }
        if kill(item.id.pid, force ? SIGKILL : SIGTERM) == 0 { return .sent }
        return errno == ESRCH ? .alreadyGone : .failed(String(cString: strerror(errno)))
    }

    /// A normal quit goes through the app itself, so it can ask about unsaved work.
    @MainActor
    public static func quit(_ group: ProcessGroup, force: Bool) -> QuitResult {
        guard group.canQuit, let bundlePath = group.bundlePath else { return .refused }
        if !force {
            let apps = group.items.compactMap { NSRunningApplication(processIdentifier: $0.id.pid) }
                .filter { $0.bundleURL?.path == bundlePath }
            if !apps.isEmpty {
                return apps.map { $0.terminate() }.contains(true) ? .sent : .failed("The app did not accept the request.")
            }
        }
        let results = group.items.map { quit($0, force: force) }
        if let failure = results.first(where: { if case .failed = $0 { true } else { false } }) { return failure }
        return results.contains(.sent) ? .sent : .alreadyGone
    }
}
