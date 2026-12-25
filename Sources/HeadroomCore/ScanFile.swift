import Foundation

/// The saved scan in a compact binary form. JSON took 42 ms to read, and much more memory than the result.
public enum ScanFile {
    private static let magic: UInt32 = 0x4852_5331  // "HRS1"
    /// Real folders are far less deep. A damaged file must not use up the stack.
    private static let deepest = 512

    public static func encode(_ scan: ScanResult) -> Data {
        var writer = Writer()
        writer.number(magic)
        writer.number(scan.date.timeIntervalSinceReferenceDate.bitPattern)
        writer.number(Int64(scan.unreadable))
        writer.number(Int64(scan.changedFolders ?? -1))
        writer.number(UInt32(scan.skipped.count))
        scan.skipped.forEach { writer.text($0) }
        writer.nodes(scan.roots, parent: nil)
        return writer.data
    }

    /// Nil when the file is damaged or from another version.
    public static func decode(_ data: Data) -> ScanResult? {
        data.withUnsafeBytes { bytes in
            var reader = Reader(bytes: bytes)
            guard reader.number(UInt32.self) == magic,
                let date = reader.number(UInt64.self), let unreadable = reader.number(Int64.self),
                let changed = reader.number(Int64.self), let count = reader.number(UInt32.self)
            else { return nil }
            var skipped: [String] = []
            for _ in 0..<count {
                guard let text = reader.text() else { return nil }
                skipped.append(text)
            }
            guard let roots = reader.nodes(parent: nil, depth: 0), reader.isAtEnd else { return nil }
            return ScanResult(
                date: Date(timeIntervalSinceReferenceDate: Double(bitPattern: date)), roots: roots, skipped: skipped,
                unreadable: Int(unreadable), changedFolders: changed < 0 ? nil : Int(changed))
        }
    }

    private struct Writer {
        var data = Data()

        mutating func number<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }

        mutating func text(_ value: String) {
            number(UInt32(value.utf8.count))
            data.append(contentsOf: value.utf8)
        }

        mutating func nodes(_ nodes: [StorageNode], parent: String?) {
            number(UInt32(nodes.count))
            for node in nodes {
                // Most paths are the parent's path and the name, so they are not stored again.
                let follows = parent.map { node.path == $0 + "/" + node.name } ?? false
                number(UInt8((node.isFolder ? 1 : 0) | (follows ? 2 : 0)))
                text(node.name)
                if !follows { text(node.path) }
                number(node.identity.device)
                number(node.identity.inode)
                number(node.size)
                number(node.smallerSize)
                self.nodes(node.children, parent: node.path)
            }
        }
    }

    private struct Reader {
        let bytes: UnsafeRawBufferPointer
        var place = 0
        var isAtEnd: Bool { place == bytes.count }

        init(bytes: UnsafeRawBufferPointer) { self.bytes = bytes }

        mutating func number<T: FixedWidthInteger & BitwiseCopyable>(_ type: T.Type) -> T? {
            let size = MemoryLayout<T>.size
            guard bytes.count - place >= size else { return nil }
            defer { place += size }
            return T(littleEndian: bytes.loadUnaligned(fromByteOffset: place, as: T.self))
        }

        mutating func text() -> String? {
            guard let count = number(UInt32.self), bytes.count - place >= Int(count) else { return nil }
            defer { place += Int(count) }
            return String(decoding: bytes[place..<place + Int(count)], as: UTF8.self)
        }

        mutating func nodes(parent: String?, depth: Int) -> [StorageNode]? {
            guard depth < deepest, let count = number(UInt32.self) else { return nil }
            var result: [StorageNode] = []
            // Not more than fit in the rest of the file, whatever the count says.
            result.reserveCapacity(min(Int(count), (bytes.count - place) / 33))
            for _ in 0..<count {
                guard let flags = number(UInt8.self), let name = text() else { return nil }
                let path: String
                if flags & 2 != 0 {
                    guard let parent else { return nil }
                    path = parent + "/" + name
                } else {
                    guard let own = text() else { return nil }
                    path = own
                }
                guard let device = number(Int32.self), let inode = number(UInt64.self),
                    let size = number(UInt64.self), let smaller = number(UInt64.self),
                    let children = nodes(parent: path, depth: depth + 1)
                else { return nil }
                result.append(StorageNode(
                    name: name, path: path, isFolder: flags & 1 != 0, identity: FileIdentity(device: device, inode: inode),
                    size: size, smallerSize: smaller, children: children))
            }
            return result
        }
    }
}
