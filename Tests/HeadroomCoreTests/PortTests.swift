import Darwin
import Foundation
import Testing
@testable import HeadroomCore

@Suite struct PortTests {
    @Test(arguments: [(":3000", "3000"), (": 30", "30"), (":", ""), ("port 8080", "8080"), ("Ports", "")])
    func understands(_ search: String, _ digits: String) { #expect(Ports.request(search) == digits) }

    @Test(arguments: ["3000", ":abc", "portal", ":123456", "photos", ""]) func ignores(_ search: String) { #expect(Ports.request(search) == nil) }

    @Test func findsAServerAndNoticesWhenItQuits() async throws {
        let server = Process()
        server.executableURL = URL(filePath: "/usr/bin/nc")
        server.arguments = ["-l", "127.0.0.1", "47613"]
        try server.run()
        defer { server.terminate() }
        var user: PortUser?
        for _ in 0..<40 where user == nil {
            try await Task.sleep(for: .milliseconds(50))
            user = Ports.inUse().first { $0.port == 47613 }
        }
        let found = try #require(user)
        #expect(found.process.id.pid == server.processIdentifier)
        #expect(found.process.canQuit)
        #expect(Ports.isRunning(found.process))
        #expect(Ports.matching("4761", in: Ports.inUse()).contains { $0.port == 47613 })
        #expect(ProcessKiller.quit(found.process, force: false) == .sent)
        server.waitUntilExit()
        #expect(!Ports.isRunning(found.process))
        #expect(!Ports.inUse().contains { $0.port == 47613 })
    }

    @Test func theExactPortComesFirst() {
        let item = ProcessItem(id: ProcessID(pid: 1, start: 1), name: "node", path: "/x", arguments: [], workingFolder: nil, footprint: 0, cpu: 0)
        let all = [80, 300, 3000, 3001, 30, 5300].map { PortUser(port: $0, process: item) }
        #expect(Ports.matching("300", in: all).map(\.port) == [300, 3000, 3001])
        #expect(Ports.matching("", in: all).count == 6)
    }
}
