import Darwin
import Foundation

/// Decides what the app may move to the Trash. Every delete passes through here.
public struct PathGuard: Sendable {
    public enum Verdict: Equatable, Sendable {
        case allowed
        case refused(String)
    }

    private let home: String
    private let device: Int32?
    private let catalogue: Set<String>
    private let ownBundle: String
    /// While this app is being removed, its own files in the Library may go too.
    private let removing: InstalledApp?

    public init(home: String = NSHomeDirectory(), ownBundle: String = Bundle.main.bundlePath, removing: InstalledApp? = nil) {
        self.removing = removing
        self.home = Self.resolve(home) ?? home
        device = FileIdentity.read(self.home)?.device
        catalogue = Set(CleanupCatalogue.rules.map { $0.path.lowercased() })
        self.ownBundle = ownBundle.lowercased()
    }

    private static let standardFolders: Set<String> = [
        "applications", "desktop", "documents", "downloads", "library", "movies", "music", "pictures", "public", "sites",
    ]
    private static let libraryPackages = [".photoslibrary", ".musiclibrary", ".tvlibrary"]

    public func check(_ path: String) -> Verdict {
        guard path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
            return .refused("This path is not valid.")
        }
        // Resolve links in the parent only. The item itself may be a link, and only the link would move.
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        guard let realParent = Self.resolve(parent), !name.isEmpty, name != "/" else {
            return .refused("This item is no longer there.")
        }
        let real = (realParent as NSString).appendingPathComponent(name)
        guard let identity = FileIdentity.read(real) else { return .refused("This item is no longer there.") }

        // The disk ignores letter case, so compare in lower case.
        let lower = real.lowercased()
        if lower == ownBundle || ownBundle.hasPrefix(lower + "/") { return .refused("This is Headroom itself.") }

        if realParent == "/Applications" {
            return lower.hasSuffix(".app") ? .allowed : .refused("Only whole apps can be removed from Applications.")
        }
        guard lower.hasPrefix(home.lowercased() + "/") else {
            return .refused("Headroom only removes items in your home folder and apps.")
        }
        guard identity.device == device else { return .refused("This is on another volume.") }

        let relative = String(lower.dropFirst(home.count + 1))
        let parts = relative.split(separator: "/").map(String.init)
        if catalogue.contains(relative) { return .allowed }
        if parts[0] == "library" { return checkLibrary(parts) }
        // Agents keep worktrees in hidden folders such as ~/.t3. `Trasher` checks their Git state.
        if parts[0].hasPrefix("."), Worktree(at: real) == nil { return .refused("Hidden folders hold settings, keys and history. Remove it in Finder if you are sure.") }
        if parts.count == 1, Self.standardFolders.contains(parts[0]) { return .refused("This is a standard macOS folder.") }
        if parts.contains(".git") { return .refused("This is part of a Git repository's history.") }
        if parts.contains(where: { part in Self.libraryPackages.contains(where: part.hasSuffix) }) {
            return .refused("This is a photo, music or TV library.")
        }
        return .allowed
    }

    private func checkLibrary(_ parts: [String]) -> Verdict {
        if parts.count >= 3, ["caches", "logs"].contains(parts[1]), !parts[2].hasPrefix("com.apple.") { return .allowed }
        if parts.count >= 5, Array(parts[1...3]) == ["developer", "xcode", "deriveddata"] { return .allowed }
        if let removing, AppRemoval.owner(of: parts, app: removing) != nil { return .allowed }
        return .refused("Apps keep their data here. Remove it from the app itself, or in Finder if you are sure.")
    }

    private static func resolve(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
