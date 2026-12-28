import Foundation

/// Lets macOS keep a file compressed on the disk. Every program still reads the same bytes from it.
public enum DiskCompression {
    /// The list of files is less than half as large this way. When anything goes wrong, the file stays as it was.
    @discardableResult
    public static func shrink(_ file: URL) -> Bool {
        let small = file.appendingPathExtension("small")
        let ditto = Process()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto")
        ditto.arguments = ["--hfsCompression", file.path, small.path]
        ditto.standardError = FileHandle.nullDevice
        guard (try? ditto.run()) != nil else { return false }
        ditto.waitUntilExit()
        if ditto.terminationStatus == 0, rename(small.path, file.path) == 0 { return true }
        unlink(small.path)
        return false
    }
}
