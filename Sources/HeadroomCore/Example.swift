#if DEBUG
import Foundation

/// Made-up numbers for the pictures in the README, so they show nobody's real apps and folders.
public enum Example {
    public static let memory = MemorySnapshot(
        total: 16 << 30, app: 7_300 << 20, wired: 1_900 << 20, compressed: 700 << 20, cached: 4_000 << 20, swapUsed: 0, pressure: .normal)
    public static let disk = DiskSnapshot(total: 494_400_000_000, available: 186_300_000_000)
    public static var cpu: Double { groups.reduce(0) { $0 + $1.cpu } }

    public static let groups: [ProcessGroup] = {
        let system = "/System/Applications/"
        let node = "/opt/homebrew/bin/node"
        let rows: [(name: String, path: String, detail: [String], folder: String?, megabytes: UInt64, cpu: Double)] = [
            ("Safari", "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app", [], nil, 2_450, 6.4), ("launchd", "/usr/libexec/launchd", [], nil, 1_330, 4.1),
            ("logd", "/usr/libexec/logd", [], nil, 410, 1.2), ("Photos", system + "Photos.app", [], nil, 980, 9.3),
            ("node", node, ["node", "vite"], "/Users/you/projects/shop", 720, 11.8), ("node", node, ["node", "api.js"], "/Users/you/projects/shop", 310, 2.6),
            ("Mail", system + "Mail.app", [], nil, 540, 0.8), ("Music", system + "Music.app", [], nil, 420, 1.9),
            ("python3", "/opt/homebrew/bin/python3", ["python3", "train.py"], "/Users/you/projects/notes", 385, 3.4),
            ("Messages", system + "Messages.app", [], nil, 290, 0.3), ("Calendar", system + "Calendar.app", [], nil, 180, 0.1),
            ("Notes", system + "Notes.app", [], nil, 150, 0.2),
        ]
        return ProcessRules.group(rows.enumerated().map { index, row in
            ProcessItem(
                id: ProcessID(pid: pid_t(90_000 + index), start: 1), name: row.name, path: row.path, arguments: row.detail,
                workingFolder: row.folder, footprint: row.megabytes << 20, cpu: row.cpu)
        })
    }()

    public static var scan: ScanResult {
        func folder(_ name: String, _ path: String, _ gigabytes: Double) -> StorageNode {
            let identity = FileIdentity(device: 1, inode: 1)
            let child = StorageNode(name: "Example", path: path + "/Example", isFolder: true, identity: identity, size: 1, smallerSize: 0, children: [])
            return StorageNode(name: name, path: path, isFolder: true, identity: identity, size: UInt64(gigabytes * 1e9), smallerSize: 0, children: [child])
        }
        return ScanResult(date: Date(), roots: [
            folder("Home folder", NSHomeDirectory(), 148.2), folder("Applications", "/Applications", 38.6),
            folder("Homebrew and /opt", "/opt", 7.4), folder("Shared Library", "/Library", 5.1), folder("Temporary files", "/private/var/folders", 3.3),
        ], skipped: [], unreadable: 0)
    }

    public static var cleanup: [CleanupItem] {
        func item(_ title: String, _ path: String, _ safety: CleanupSafety, _ megabytes: UInt64, days: Double, effect: String = "The next build makes it again.",
                  proof: String = "Tools fill this folder by themselves.", usedBy: String? = nil, checks: [String] = ["No program of yours has it open"]) -> CleanupItem {
            CleanupItem(
                title: title, effect: effect, proof: proof, path: "/Users/you/" + path, safety: safety, identity: FileIdentity(device: 1, inode: 1),
                size: megabytes * 1_000_000, lastChanged: Date().addingTimeInterval(-days * 86400), usedBy: usedBy, checks: checks, onlyHere: [])
        }
        return [
            item("Xcode build files", "Library/Developer/Xcode/DerivedData", .rebuildable, 19_400, days: 3),
            item("npm download cache", ".npm/_cacache", .rebuildable, 8_100, days: 0),
            item("fix-checkout", "worktrees/fix-checkout", .finishedWorktree, 1_300, days: 2,
                 effect: "The branch fix-checkout stays in shop. \"git worktree add\" makes it again.", proof: "This is an extra working copy of shop, made for one task.",
                 checks: ["Its work is already in origin/main", "No uncommitted files", "No program of yours has it open"]),
            item("Old downloads", "Downloads/old", .review, 2_700, days: 90), item("Homebrew downloads", "Library/Caches/Homebrew", .rebuildable, 620, days: 1, usedBy: "brew"),
        ]
    }

    public static let snippets = [
        Snippet(name: "Calendar link", text: "Pick any time that works: cal.example.com/you", keyword: "#cal"), Snippet(name: "Address", text: "1 Example Street", keyword: "#home"),
        Snippet(name: "Thank you", text: "Thanks for the quick answer!", keyword: "#ty"),
    ]
    public static let clips = [
        "Packing list.txt", "Pick up film from the lab", "https://example.com/recipes/ramen", "Two tickets, window seats", "Boarding at gate 14",
        "https://example.com/dunes-hike", "Dinner on Friday at 7, table for four",
    ]
}
#endif
