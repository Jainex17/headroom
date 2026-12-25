import Darwin
import Foundation

/// A pid can be reused after a process ends. The start time tells the two apart.
public struct ProcessID: Hashable, Sendable {
    public let pid: pid_t
    public let start: UInt64
}

public struct ProcessItem: Identifiable, Sendable {
    public let id: ProcessID
    public let name: String
    public let path: String
    public let arguments: [String]
    public let workingFolder: String?
    public let footprint: UInt64
    /// Percent of the whole Mac, so all processes together reach at most 100.
    public let cpu: Double
    public var canQuit: Bool { ProcessRules.canQuit(path: path, pid: id.pid) }
}

public struct ProcessGroup: Identifiable, Sendable {
    public let id: String
    public let name: String
    /// Set only for apps. Tools that merely share a name are never quit together.
    public let bundlePath: String?
    public var items: [ProcessItem]
    public let footprint: UInt64
    public var cpu: Double
    /// The part of `cpu` that no listed process accounts for.
    public var unlistedCPU = 0.0
    public var canQuit: Bool { bundlePath != nil && items.allSatisfy(\.canQuit) }
}

public enum ProcessOrder: Sendable { case memory, cpu }

public struct ProcessSample: Sendable {
    public let groups: [ProcessGroup]
    /// Percent of the whole Mac since the sample before. Nil for the first one.
    public let cpu: Double?
}

public enum ProcessRules {
    public static let systemGroupName = "macOS background processes"

    public static func isSystem(path: String) -> Bool {
        if path.isEmpty { return true }
        let userFacing = [
            "/System/Applications/",
            "/System/Volumes/Preboot/Cryptexes/App/System/Applications/",
            "/System/Cryptexes/App/System/Applications/",
        ]
        if userFacing.contains(where: path.hasPrefix) { return false }
        return ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains(where: path.hasPrefix)
    }

    public static func canQuit(path: String, pid: pid_t) -> Bool {
        pid > 1 && pid != getpid() && !isSystem(path: path)
    }

    /// Chrome's helpers live inside Google Chrome.app, so the outermost bundle is the app.
    public static func bundlePath(of path: String) -> String? {
        var current = ""
        for part in path.split(separator: "/") {
            current += "/" + part
            if part.hasSuffix(".app") { return current }
        }
        return nil
    }

    public static func toolName(path: String, arguments: [String]) -> String {
        let file = (path as NSString).lastPathComponent
        guard isVersion(file) else { return file }
        // Claude Code's binary is named after its version, for example "2.1.358".
        if let first = arguments.first {
            let title = (first as NSString).lastPathComponent
            if !title.isEmpty, !isVersion(title) { return title }
        }
        let folders = path.split(separator: "/").dropLast().map(String.init)
        return folders.last { !isVersion($0) && $0 != "versions" && $0 != "bin" } ?? file
    }

    private static func isVersion(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isNumber || $0 == "." }
    }

    public static func group(_ items: [ProcessItem]) -> [ProcessGroup] {
        let keyed = Dictionary(grouping: items) { item -> String in
            if isSystem(path: item.path) { return systemGroupName }
            return bundlePath(of: item.path) ?? "tool:" + item.name
        }
        let groups = keyed.map { key, members in
            let bundle = key.hasPrefix("/") ? key : nil
            let name = bundle.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
            return ProcessGroup(
                id: key,
                name: name ?? (key == systemGroupName ? key : members[0].name),
                bundlePath: bundle,
                items: members,
                footprint: members.reduce(0) { $0 + $1.footprint },
                cpu: members.reduce(0) { $0 + $1.cpu }
            )
        }
        return sort(groups, by: .memory)
    }

    /// Largest first, also inside each group.
    public static func sort(_ groups: [ProcessGroup], by order: ProcessOrder) -> [ProcessGroup] {
        groups.map { group in
            var group = group
            group.items.sort { order == .cpu && $0.cpu != $1.cpu ? $0.cpu > $1.cpu : $0.footprint > $1.footprint }
            return group
        }
        .sorted { order == .cpu && $0.cpu != $1.cpu ? $0.cpu > $1.cpu : ($0.footprint, $1.name) > ($1.footprint, $0.name) }
    }

    /// Processes of other users and ones that just ended cannot be measured one by one.
    /// Their part goes to the macOS group, so the list adds up to the total.
    public static func addingRest(of total: Double, to groups: [ProcessGroup]) -> [ProcessGroup] {
        let rest = total - groups.reduce(0) { $0 + $1.cpu }
        guard rest > 0, let index = groups.firstIndex(where: { $0.id == systemGroupName }) else { return groups }
        var groups = groups
        groups[index].cpu += rest
        groups[index].unlistedCPU = rest
        return groups
    }
}

/// Lists the current user's processes. Other users' processes need admin rights to quit.
public actor ProcessSampler {
    private struct Details {
        let name: String
        let path: String
        let arguments: [String]
        let workingFolder: String?
    }

    private var details: [ProcessID: Details] = [:]
    private var lastTicks: [ProcessID: UInt64] = [:]
    private var lastSample: UInt64 = 0
    private var lastLoad: ProcessorTicks?

    public init() {}

    /// Takes about 2 ms, and 11 ms the first time.
    public func sample() -> ProcessSample {
        let now = mach_absolute_time()
        let load = ProcessorTicks.read()
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        let elapsed = lastSample == 0 ? 0 : now - lastSample
        var items: [ProcessItem] = []
        var ticks: [ProcessID: UInt64] = [:]
        var known: [ProcessID: Details] = [:]

        for pid in ProcessTable.pids() where ProcessTable.isMine(pid) {
            guard let usage = ProcessTable.usage(pid) else { continue }
            let id = ProcessID(pid: pid, start: usage.ri_proc_start_abstime)
            let info = details[id] ?? describe(pid)
            known[id] = info
            // Usage times and mach_absolute_time share a unit, so no conversion is needed.
            let used = usage.ri_user_time + usage.ri_system_time
            ticks[id] = used
            var cpu = 0.0
            // A process that started after the last sample did all its work since then.
            if elapsed > 0, let before = lastTicks[id] ?? (id.start >= lastSample ? 0 : nil), used >= before {
                cpu = Double(used - before) / Double(elapsed) / cores * 100
            }
            items.append(ProcessItem(
                id: id, name: info.name, path: info.path, arguments: info.arguments,
                workingFolder: info.workingFolder, footprint: usage.ri_phys_footprint, cpu: cpu
            ))
        }
        details = known
        lastTicks = ticks
        lastSample = now
        let total = load.flatMap { load in lastLoad.flatMap { load.percent(since: $0) } }
        lastLoad = load
        let groups = ProcessRules.group(items)
        return ProcessSample(groups: total.map { ProcessRules.addingRest(of: $0, to: groups) } ?? groups, cpu: total)
    }

    private func describe(_ pid: pid_t) -> Details {
        let path = ProcessTable.path(pid)
        let arguments = ProcessTable.arguments(pid)
        return Details(
            name: ProcessRules.toolName(path: path, arguments: arguments),
            path: path, arguments: arguments, workingFolder: ProcessTable.workingFolder(pid)
        )
    }
}

/// Thin wrappers over libproc and sysctl.
enum ProcessTable {
    static func pids() -> [pid_t] {
        var buffer = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 256)
        let count = proc_listallpids(&buffer, Int32(buffer.count * MemoryLayout<pid_t>.size))
        return buffer.prefix(Int(max(0, count))).filter { $0 > 0 }
    }

    static func isMine(_ pid: pid_t) -> Bool {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size && info.pbsi_uid == getuid()
    }

    static func usage(_ pid: pid_t) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? info : nil
    }

    static func startDate(_ pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec))
    }

    static func path(_ pid: pid_t) -> String {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : ""
    }

    static func workingFolder(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = text(info.pvi_cdir.vip_path)
        return path.isEmpty ? nil : path
    }

    static func arguments(_ pid: pid_t) -> [String] {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        // Layout: argument count, executable path, padding zeros, then the arguments.
        var index = 4
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var result: [String] = []
        while result.count < count, index < size {
            let end = buffer[index..<size].firstIndex(of: 0) ?? size
            result.append(String(decoding: buffer[index..<end], as: UTF8.self))
            index = end + 1
        }
        return result
    }

    /// Folders that hold a file some process has open now.
    static func foldersWithOpenFiles() -> [String] {
        var folders: Set<String> = []
        for pid in pids() where isMine(pid) {
            for file in openFiles(pid) { folders.insert((file as NSString).deletingLastPathComponent) }
        }
        return folders.filter { $0.count > 1 }.sorted()
    }

    static func openFiles(_ pid: pid_t) -> [String] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        guard filled > 0 else { return [] }
        return descriptors.prefix(Int(filled) / stride).compactMap { descriptor in
            guard descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
            return text(info.pvip.vip_path)
        }
    }

    private static func text<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

/// Answers "is anything using this folder right now?" before a delete.
public struct PathUsage: Sendable {
    private let users: [(name: String, paths: [String])]
    /// Commands that started in the last five minutes, such as "npm".
    private let recentCommands: Set<String>

    public static func read() -> PathUsage {
        var users: [(name: String, paths: [String])] = []
        var recentCommands: Set<String> = []
        for pid in ProcessTable.pids() where pid != getpid() && ProcessTable.isMine(pid) {
            let path = ProcessTable.path(pid)
            // Finder and Spotlight helpers open folders just to show them.
            if ProcessRules.isSystem(path: path) { continue }
            let arguments = ProcessTable.arguments(pid)
            if let start = ProcessTable.startDate(pid), Date().timeIntervalSince(start) < 300 {
                recentCommands.formUnion(commands(path: path, arguments: arguments))
            }
            var paths = [path] + ProcessTable.openFiles(pid)
            if let folder = ProcessTable.workingFolder(pid) { paths.append(folder) }
            for argument in arguments {
                // Covers both "/a/b" and "--dir=/a/b".
                if let slash = argument.firstIndex(of: "/") { paths.append(String(argument[slash...])) }
            }
            let bundle = ProcessRules.bundlePath(of: path)
            let name = bundle.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
            users.append((name ?? ProcessRules.toolName(path: path, arguments: arguments), paths))
        }
        return PathUsage(users: users, recentCommands: recentCommands)
    }

    /// npm runs as "node .../npm" and then renames itself "npm install x". Homebrew runs as "bash ... brew.sh".
    static func commands(path: String, arguments: [String]) -> Set<String> {
        let title = arguments.first?.split(separator: " ").first.map(String.init)
        let names = [path] + (title.map { [$0] } ?? []) + arguments.prefix(6)
        return Set(names.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension })
    }

    /// Who makes it unsafe to move this now: a program that has it open, or a tool that may be filling it.
    public func blocker(of path: String) -> String? {
        if let user = user(of: path) { return user }
        let rule = CleanupCatalogue.rules.first { path.hasSuffix("/" + $0.path) }
        return rule?.tools.first(where: recentCommands.contains)
    }

    public func user(of folder: String) -> String? {
        let target = folder.lowercased()
        return users.first { user in
            user.paths.contains { path in
                let path = path.lowercased()
                return path == target || path.hasPrefix(target + "/")
            }
        }?.name
    }
}
