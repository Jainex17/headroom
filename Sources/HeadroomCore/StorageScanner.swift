import CDiskWalk
import Darwin
import Foundation

/// Identifies a file or folder on disk, so a path that now holds something else is noticed.
public struct FileIdentity: Codable, Hashable, Sendable {
    public let device: Int32
    public let inode: UInt64

    public init(device: Int32, inode: UInt64) {
        self.device = device
        self.inode = inode
    }

    public static func read(_ path: String) -> FileIdentity? {
        var info = stat()
        return lstat(path, &info) == 0 ? FileIdentity(device: info.st_dev, inode: info.st_ino) : nil
    }
}

public struct StorageNode: Codable, Identifiable, Sendable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let isFolder: Bool
    public let identity: FileIdentity
    public var size: UInt64
    /// Total of the items in this folder that are too small to list.
    public var smallerSize: UInt64
    /// Largest first.
    public var children: [StorageNode]

    public init(
        name: String, path: String, isFolder: Bool, identity: FileIdentity,
        size: UInt64, smallerSize: UInt64, children: [StorageNode]
    ) {
        self.name = name
        self.path = path
        self.isFolder = isFolder
        self.identity = identity
        self.size = size
        self.smallerSize = smallerSize
        self.children = children
    }

    public func node(at target: String) -> StorageNode? {
        if path == target { return self }
        guard target.hasPrefix(path + "/") else { return nil }
        for child in children {
            if let found = child.node(at: target) { return found }
        }
        return nil
    }

    /// Removes the item at `target` and returns its size.
    @discardableResult
    public mutating func remove(_ target: String) -> UInt64 {
        guard target.hasPrefix(path + "/") else { return 0 }
        var removed: UInt64 = 0
        if let index = children.firstIndex(where: { $0.path == target }) {
            removed = children.remove(at: index).size
        } else {
            for index in children.indices {
                removed = children[index].remove(target)
                if removed > 0 { break }
            }
            children.sort { $0.size > $1.size }
        }
        size -= min(size, removed)
        return removed
    }
}

public struct ScanRoot: Sendable {
    public let title: String
    public let path: String
    public init(title: String, path: String) {
        self.title = title
        self.path = path
    }

    public static func standard(home: String) -> [ScanRoot] {
        var roots = [
            ScanRoot(title: "Home folder", path: home),
            ScanRoot(title: "Applications", path: "/Applications"),
            ScanRoot(title: "Homebrew and /opt", path: "/opt"),
            ScanRoot(title: "Shared Library", path: "/Library"),
            ScanRoot(title: "/usr/local", path: "/usr/local"),
        ]
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        if confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0,
            let resolved = realpath(buffer, nil) {
            let temp = String(cString: resolved)
            free(resolved)
            roots.append(ScanRoot(title: "Temporary files", path: (temp as NSString).deletingLastPathComponent))
        }
        return roots
    }
}

public struct ScanResult: Codable, Sendable {
    public var date: Date
    public var roots: [StorageNode]
    public var skipped: [String]
    public var unreadable: Int
    /// How many folders were read again. Nil after a full scan.
    public var changedFolders: Int?

    public init(date: Date, roots: [StorageNode], skipped: [String], unreadable: Int, changedFolders: Int? = nil) {
        self.changedFolders = changedFolders
        self.date = date
        self.roots = roots
        self.skipped = skipped
        self.unreadable = unreadable
    }

    public var total: UInt64 { roots.reduce(0) { $0 + $1.size } }

    public func node(at path: String) -> StorageNode? {
        for root in roots { if let found = root.node(at: path) { return found } }
        return nil
    }

    public mutating func remove(_ path: String) -> UInt64 {
        for index in roots.indices {
            let removed = roots[index].remove(path)
            if removed > 0 { return removed }
        }
        return 0
    }
}

public struct ScanProgress: Sendable {
    public var files = 0
    public var bytes: UInt64 = 0
    public init() {}
}

public final class ScanControl: Sendable {
    // The C side uses atomics and a lock, so any thread may call it.
    fileprivate nonisolated(unsafe) let handle = walk_control_create()!
    public init() {}
    deinit { walk_control_free(handle) }

    public var progress: ScanProgress {
        var progress = ScanProgress()
        progress.files = Int(walk_control_files(handle))
        progress.bytes = walk_control_bytes(handle)
        return progress
    }
    public var isCancelled: Bool { walk_control_is_cancelled(handle) }
    public func cancel() { walk_control_cancel(handle) }
}

public enum ScanKind: Sendable {
    /// Reads every folder.
    case full
    /// Reads only folders that changed since the saved index. No result when that is not possible.
    case quick
    case quickOrFull
}

/// Swift side of the parallel walk in CDiskWalk.
public enum StorageScanner {
    /// A quick scan can count a small hard linked file twice, so start fresh now and then.
    static let longestWithoutFullScan: TimeInterval = 7 * 86_400
    /// Reading more folders than this one by one saves nothing over a full scan.
    private static let mostChanges = 60_000

    /// Returns nil when cancelled. With `index`, the scan leaves a file there that makes the next one quick.
    public static func scan(
        roots: [ScanRoot], skipping: Set<String> = [], listFrom minimum: UInt64 = 4_000_000,
        control: ScanControl = ScanControl(), kind: ScanKind = .full, index: URL? = nil
    ) async -> ScanResult? {
        let skipping = skipping.sorted()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                startThread {
                    let result = withCStrings(roots.map(\.path)) { paths in
                        withCStrings(skipping) { skip in
                            var changed: Int?
                            var found: OpaquePointer?
                            if kind != .full, let index {
                                found = refreshed(index, roots: roots.map(\.path), paths, skip, minimum, control, &changed)
                            }
                            if found == nil, kind != .quick, !control.isCancelled {
                                // Taken before reading, so nothing that changes during the scan is missed later.
                                var stamp = index_stamp()
                                stamp.event = current_change_event()
                                stamp.full_scan = Int64(Date().timeIntervalSince1970)
                                let logged = change_log_id(roots.first?.path ?? "/", &stamp.log_id)
                                found = disk_index_scan(paths, skip, minimum, control.handle)
                                if !logged { stamp.event = 0 }
                                disk_index_set_stamp(found, stamp)
                            }
                            guard let found, !control.isCancelled else {
                                disk_index_free(found)
                                return (nil as ScanResult?, nil as OpaquePointer?)
                            }
                            var result = summary(found, roots: roots, skipping: skipping)
                            result.changedFolders = changed
                            return (result, found)
                        }
                    }
                    nonisolated(unsafe) let kept = result.1
                    continuation.resume(returning: result.0)
                    // Saving comes last, so nobody waits for it.
                    if let index, let kept {
                        try? FileManager.default.createDirectory(at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
                        if disk_index_save(kept, index.path) { DiskCompression.shrink(index) }
                    }
                    disk_index_free(kept)
                }
            }
        } onCancel: {
            control.cancel()
        }
    }

    /// The saved index, brought up to date. Nil when only a full scan gives right numbers.
    private static func refreshed(
        _ file: URL, roots: [String], _ paths: UnsafePointer<UnsafePointer<CChar>?>, _ skip: UnsafePointer<UnsafePointer<CChar>?>,
        _ minimum: UInt64, _ control: ScanControl, _ changed: inout Int?
    ) -> OpaquePointer? {
        guard let index = disk_index_load(file.path, paths, skip, minimum) else { return nil }
        var stamp = disk_index_stamp(index)
        var now = index_stamp()
        var changes = folder_changes()
        let age = Date().timeIntervalSince1970 - TimeInterval(stamp.full_scan)
        guard (0..<longestWithoutFullScan).contains(age), change_log_id(roots.first ?? "/", &now.log_id),
            withUnsafeBytes(of: stamp.log_id, { old in withUnsafeBytes(of: now.log_id) { old.elementsEqual($0) } }),
            changes_since(stamp.event, paths, 3, &changes)
        else {
            disk_index_free(index)
            return nil
        }
        defer { folder_changes_free(&changes) }
        guard changes.count <= mostChanges else {
            disk_index_free(index)
            return nil
        }
        disk_index_refresh(index, UnsafePointer(changes.folders).map { UnsafeRawPointer($0).assumingMemoryBound(to: UnsafePointer<CChar>?.self) },
            changes.deep, changes.count, control.handle)
        // macOS reports a write only when the file closes. Databases and disk images stay open for days.
        let open = ProcessTable.foldersWithOpenFiles()
        withCStrings(open) {
            disk_index_refresh(index, $0, [Bool](repeating: false, count: open.count), open.count, control.handle)
        }
        changed = changes.count + open.count
        stamp.event = changes.event
        disk_index_set_stamp(index, stamp)
        return index
    }

    private static func summary(_ index: OpaquePointer, roots: [ScanRoot], skipping: [String]) -> ScanResult {
        var found = [Bool](repeating: false, count: skipping.count + 1)
        var unreadable: UInt64 = 0
        let tree = disk_index_summary(index, &unreadable, &found)
        defer { scan_node_free(tree) }
        let titles = Dictionary(roots.map { ($0.path, $0.title) }, uniquingKeysWith: { first, _ in first })
        var nodes: [StorageNode] = []
        var next = tree
        while let root = next {
            let path = String(cString: root.pointee.name)
            nodes.append(node(root.pointee, path: path, name: titles[path] ?? path))
            next = root.pointee.next
        }
        return ScanResult(
            date: Date(), roots: nodes.sorted { $0.size > $1.size },
            skipped: zip(skipping, found).filter(\.1).map(\.0), unreadable: Int(unreadable))
    }

    private static func node(_ tree: scan_node, path: String, name: String) -> StorageNode {
        var children: [StorageNode] = []
        var next = tree.children
        while let child = next {
            let name = String(cString: child.pointee.name)
            children.append(node(child.pointee, path: path + "/" + name, name: name))
            next = child.pointee.next
        }
        return StorageNode(
            name: name, path: path, isFolder: tree.is_folder, identity: FileIdentity(device: tree.device, inode: tree.inode),
            size: tree.size, smallerSize: tree.smaller, children: children.sorted { $0.size > $1.size })
    }

    /// Space that comes back if this item is deleted. Blocks shared with APFS clones or
    /// with hard links outside the item stay on disk, so they are not counted.
    public static func freeableSize(_ path: String) async -> UInt64 {
        await measure([(path, true)])[0].size
    }

    public struct Measure: Sendable {
        public var size: UInt64
        /// When the newest file inside changed.
        public var lastChanged: Date?
    }

    /// Measures all items together. `privateOnly` is slower and matters only for folders
    /// whose files are cloned elsewhere.
    public static func measure(_ items: [(path: String, privateOnly: Bool)], skipping: [String] = []) async -> [Measure] {
        await onOwnThread {
            var results = items.map { measureFile($0.path) }
            let folders = results.indices.filter { results[$0] == nil }
            withCStrings(folders.map { items[$0].path }) { paths in
                var requests = folders.enumerated().map {
                    folder_measure(path: paths[$0.offset], private_only: items[$0.element].privateOnly, bytes: 0, newest_change: 0)
                }
                withCStrings(skipping) { measure_folders(&requests, requests.count, $0) }
                for (index, request) in zip(folders, requests) {
                    let changed = request.newest_change > 0 ? Date(timeIntervalSince1970: TimeInterval(request.newest_change)) : nil
                    results[index] = Measure(size: request.bytes, lastChanged: changed)
                }
            }
            return results.map { $0 ?? Measure(size: 0) }
        }
    }

    /// Nil for a folder.
    private static func measureFile(_ path: String) -> Measure? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return Measure(size: 0) }
        if info.st_mode & S_IFMT == S_IFDIR { return nil }
        let size = info.st_nlink > 1 ? 0 : privateSize(path) ?? UInt64(max(0, info.st_blocks)) * 512
        return Measure(size: size, lastChanged: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)))
    }

    static func findFolders(named names: [String], in root: String, depth: Int32) -> [String] {
        var found: [String] = []
        withCStrings(names) { names in
            withUnsafeMutablePointer(to: &found) { found in
                find_folders(root, depth, names, { context, path in
                    guard let path else { return }
                    context?.assumingMemoryBound(to: [String].self).pointee.append(String(cString: path))
                }, found)
            }
        }
        return found
    }

    /// Passes a C list that ends with NULL.
    private static func withCStrings<T>(_ strings: [String], _ body: (UnsafePointer<UnsafePointer<CChar>?>) -> T) -> T {
        let copies = strings.map { strdup($0) }
        defer { copies.forEach { free($0) } }
        return (copies.map { $0.map { UnsafePointer($0) } } + [nil]).withUnsafeBufferPointer { body($0.baseAddress!) }
    }

    private static func privateSize(_ path: UnsafePointer<CChar>?) -> UInt64? {
        guard let path else { return nil }
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // Reply layout: 4 byte length, then the 8 byte size.
        var reply = [UInt8](repeating: 0, count: 16)
        let options = UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED)
        guard getattrlist(path, &request, &reply, reply.count, options) == 0 else { return nil }
        return reply.withUnsafeBytes {
            guard $0.loadUnaligned(as: UInt32.self) >= 12 else { return nil }
            return UInt64(max(0, $0.loadUnaligned(fromByteOffset: 4, as: Int64.self)))
        }
    }

    /// Reading the disk blocks its thread, so it must not run on Swift's shared ones.
    private static func onOwnThread<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            startThread { continuation.resume(returning: work()) }
        }
    }

    private static func startThread(_ work: @escaping @Sendable () -> Void) {
        let thread = Thread(block: work)
        thread.qualityOfService = .userInitiated
        thread.stackSize = 8 << 20
        thread.start()
    }
}
