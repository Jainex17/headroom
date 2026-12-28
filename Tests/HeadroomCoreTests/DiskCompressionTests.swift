import Foundation
import Testing
@testable import HeadroomCore

@Suite struct DiskCompressionTests {
    @Test func keepsTheBytesAndTheRights() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "headroom-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "index")
        let data = Data((0..<400_000).map { UInt8($0 / 100 % 251) })
        #expect(FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]))
        #expect(DiskCompression.shrink(file))
        #expect(try Data(contentsOf: file) == data)
        var info = stat()
        #expect(stat(file.path, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o600)
        #expect(info.st_blocks * 512 < 200_000)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["index"])
    }

    @Test func leavesNothingBehindWhenTheFileIsMissing() {
        let file = FileManager.default.temporaryDirectory.appending(path: "headroom-missing-\(UUID().uuidString)")
        #expect(!DiskCompression.shrink(file))
        #expect(!FileManager.default.fileExists(atPath: file.path + ".small"))
    }
}
