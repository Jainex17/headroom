import Foundation
import Testing
@testable import HeadroomCore

struct ScanFileTests {
    private func node(_ name: String, _ path: String, _ children: [StorageNode] = []) -> StorageNode {
        StorageNode(name: name, path: path, isFolder: !children.isEmpty, identity: FileIdentity(device: -3, inode: .max - 1),
                    size: 1 << 40, smallerSize: 7, children: children)
    }

    private func json(_ scan: ScanResult) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(scan)
    }

    private var scan: ScanResult {
        ScanResult(
            date: Date(timeIntervalSinceReferenceDate: 12345.678),
            roots: [node("Home folder", "/Users/x", [node("a\nb\t\u{e9}", "/Users/x/a\nb\t\u{e9}", [node("c", "/Users/x/a\nb\t\u{e9}/c")]), node("", "/other")])],
            skipped: ["/Users/x/Desktop", ""], unreadable: 4)
    }

    @Test func savedScanComesBackTheSame() throws {
        var scan = scan
        for changed in [nil, 0, 12] {
            scan.changedFolders = changed
            let back = try #require(ScanFile.decode(ScanFile.encode(scan)))
            #expect(try json(back) == json(scan))
        }
    }

    @Test func damagedFilesAreRefused() {
        let data = ScanFile.encode(scan)
        for length in 0..<data.count { #expect(ScanFile.decode(data.prefix(length)) == nil) }
        #expect(ScanFile.decode(data + [0]) == nil)
        // Any changed byte may give other text or numbers, but never a crash.
        for index in data.indices {
            var broken = data
            broken[index] = 0xFF
            _ = ScanFile.decode(broken)
        }
    }
}
