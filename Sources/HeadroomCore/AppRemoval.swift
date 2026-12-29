import Darwin
import Foundation

public struct InstalledApp: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    /// Such as "com.tinyspeck.slackmacgap". Nil when the app does not say.
    public let bundleID: String?

    public init(path: String, name: String, bundleID: String?) {
        (self.path, self.name, self.bundleID) = (path, name, bundleID)
    }

    public init(path: String) {
        let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist")
        let id = info?["CFBundleIdentifier"] as? String
        self.init(path: path, name: String((path as NSString).lastPathComponent.dropLast(4)), bundleID: id?.isEmpty == false ? id : nil)
    }

    /// Every app a user can see, also the ones that cannot be removed.
    public static func all(home: String = NSHomeDirectory()) -> [InstalledApp] {
        var found: [InstalledApp] = []
        func add(_ folder: String, deep: Bool) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where !name.hasPrefix(".") {
                let path = folder + "/" + name
                if name.hasSuffix(".app") { found.append(InstalledApp(path: path)) } else if deep, !name.contains(".") { add(path, deep: false) }
            }
        }
        for folder in ["/Applications", home + "/Applications", "/System/Applications"] { add(folder, deep: true) }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Safari is in Applications too, but macOS protects it.
    public static func isRemovable(_ path: String, home: String = NSHomeDirectory(), ownBundle: String = Bundle.main.bundlePath) -> Bool {
        let folder = (path as NSString).deletingLastPathComponent
        guard path.hasSuffix(".app"), folder == "/Applications" || folder == home + "/Applications", path.lowercased() != ownBundle.lowercased() else { return false }
        var info = stat()
        return lstat(path, &info) == 0 && info.st_flags & UInt32(SF_RESTRICTED) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}

/// One file or folder that an app left in the Library.
public struct Leftover: Identifiable, Sendable {
    public enum Reason: Sendable {
        /// Its name is the app's own identifier.
        case identifier
        /// Its name only starts with the identifier. Chrome for Testing is another program than Chrome.
        case similar
        /// It only has the same name, so another program could own it.
        case name
        /// Another copy of the app, or another app, uses it too.
        case shared(String)
    }
    public var id: String { path }
    public let path: String
    public let identity: FileIdentity
    public let size: UInt64
    /// "Settings" or "App data".
    public let kind: String
    public let reason: Reason
    /// Only what surely belongs to the app is chosen from the start.
    public var isSure: Bool { if case .identifier = reason { true } else { false } }
}

/// Finds what an app leaves behind. macOS has no list of it, so this looks at the folders where apps must use their identifier or name.
public enum AppRemoval {
    /// Folders in the Library, in lower case, and what is in them. Items directly in them can go, never the folders.
    private static let places: [(folder: [String], kind: String)] = [
        (["application support"], "App data"), (["caches"], "Cache"), (["preferences"], "Settings"), (["preferences", "byhost"], "Settings"),
        (["saved application state"], "Open windows"), (["httpstorages"], "Web data"), (["webkit"], "Web data"), (["cookies"], "Cookies"), (["logs"], "Logs"),
        (["launchagents"], "Background task"), (["containers"], "App data"), (["application scripts"], "Scripts"),
    ]
    /// macOS asks the user before an app may look in here, so only with Full Disk Access.
    private static let privateFolders: Set<String> = ["containers", "application scripts"]
    private static let endings = [".plist", ".savedstate", ".binarycookies"]

    /// Why this item is the app's. `parts` is the path in the home folder, in lower case, starting with "library".
    static func owner(of parts: [String], app: InstalledApp) -> Leftover.Reason? {
        guard parts.count >= 3, let name = parts.last, places.contains(where: { $0.folder == Array(parts[1..<(parts.count - 1)]) }) else { return nil }
        return owner(ofFile: name, app: app)
    }

    static func owner(ofFile file: String, app: InstalledApp) -> Leftover.Reason? {
        let file = file.lowercased()
        let bare = endings.first(where: file.hasSuffix).map { String(file.dropLast($0.count)) } ?? file
        // Files of macOS and of Apple's apps stay.
        guard !bare.isEmpty, !bare.hasPrefix("com.apple.") else { return nil }
        if let id = app.bundleID?.lowercased(), !id.hasPrefix("com.apple.") {
            if bare == id { return .identifier }
            // "com.google" would match every app of Google, so a short identifier must fit exactly.
            if id.split(separator: ".").count >= 3, bare.hasPrefix(id + ".") { return isKnownEnding(bare.dropFirst(id.count + 1)) ? .identifier : .similar }
        }
        return app.name.count >= 3 && bare == app.name.lowercased() ? .name : nil
    }

    /// `others` are all other apps. Chrome Canary's identifier starts with Chrome's, and its files must stay.
    public static func leftovers(of app: InstalledApp, others: [InstalledApp], home: String = NSHomeDirectory(), includePrivate: Bool) async -> [Leftover] {
        let others = others.filter { $0.path != app.path }
        var found: [(path: String, identity: FileIdentity, kind: String, reason: Leftover.Reason)] = []
        for place in places where includePrivate || !privateFolders.contains(place.folder[0]) {
            let folder = home + "/Library/" + place.folder.joined(separator: "/")
            // The disk ignores letter case, so this finds "Application Support". The real name is nicer to show.
            guard let real = realpath(folder, nil) else { continue }
            defer { free(real) }
            let parent = String(cString: real)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: parent)) ?? [] {
                guard var reason = owner(ofFile: name, app: app) else { continue }
                let path = parent + "/" + name
                guard let identity = FileIdentity.read(path) else { continue }
                let rivals = others.filter { owner(ofFile: name, app: $0) != nil }
                let length = app.bundleID?.count ?? 0
                if fitsIdentifier(reason) {
                    // It belongs to the app with the longest identifier that fits.
                    if rivals.contains(where: { ($0.bundleID?.count ?? 0) > length && fitsIdentifier(owner(ofFile: name, app: $0)) }) { continue }
                    if let twin = rivals.first(where: { $0.bundleID?.lowercased() == app.bundleID?.lowercased() }) { reason = .shared(twin.name) }
                } else if let rival = rivals.first {
                    reason = .shared(rival.name)
                }
                found.append((path, identity, place.kind, reason))
            }
        }
        let sizes = await StorageScanner.measure(found.map { ($0.path, false) })
        return zip(found, sizes).map { Leftover(path: $0.path, identity: $0.identity, size: $1.size, kind: $0.kind, reason: $0.reason) }
            .sorted { ($0.isSure ? 0 : 1, $1.size, $0.path) < ($1.isSure ? 0 : 1, $0.size, $1.path) }
    }

    /// The app and its helpers that run now.
    public static func processes(of app: InstalledApp) -> [ProcessItem] {
        ProcessTable.pids().filter(ProcessTable.isMine).compactMap { pid in
            let path = ProcessTable.path(pid)
            guard ProcessRules.bundlePath(of: path) == app.path, let usage = ProcessTable.usage(pid) else { return nil }
            return ProcessItem(id: ProcessID(pid: pid, start: usage.ri_proc_start_abstime), name: app.name, path: path, arguments: [], workingFolder: nil, footprint: usage.ri_phys_footprint, cpu: 0)
        }
    }

    /// "ShipIt" is the updater inside many apps. Settings for one Mac end with the number of that Mac.
    private static func isKnownEnding(_ text: Substring) -> Bool {
        text == "shipit" || text.wholeMatch(of: /[0-9a-f]{12}|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/) != nil
    }

    private static func fitsIdentifier(_ reason: Leftover.Reason?) -> Bool {
        switch reason {
        case .identifier, .similar: true
        default: false
        }
    }

    /// The app goes first. When it stays, its files stay too, or it would start empty the next time.
    public static func remove(_ app: InstalledApp, identity: FileIdentity, leftovers: [Leftover], with trasher: Trasher) -> TrashOutcome {
        var outcome = trasher.trash([TrashRequest(path: app.path, identity: identity)])
        guard outcome.failures.isEmpty else { return outcome }
        let rest = trasher.trash(leftovers.map { TrashRequest(path: $0.path, identity: $0.identity) })
        outcome.moved += rest.moved
        outcome.failures += rest.failures
        return outcome
    }
}
