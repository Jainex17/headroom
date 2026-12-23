import Foundation

/// A throwaway home folder. Tests never touch real user files.
final class TempHome {
    let path: String
    init() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let real = realpath(base.path, nil)!
        path = String(cString: real)
        free(real)
    }
    deinit { try? FileManager.default.removeItem(atPath: path) }

    @discardableResult
    func file(_ name: String, kilobytes: Int = 4) -> String {
        let full = path + "/" + name
        let folder = (full as NSString).deletingLastPathComponent
        try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // Random bytes, so the file system cannot store them in less space.
        let bytes = (0..<kilobytes * 128).map { _ in UInt64.random(in: .min ... .max) }
        try! bytes.withUnsafeBytes { Data($0) }.write(to: URL(fileURLWithPath: full))
        return full
    }
}

func shell(_ command: String) -> String {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command]
    process.standardOutput = pipe
    try! process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
