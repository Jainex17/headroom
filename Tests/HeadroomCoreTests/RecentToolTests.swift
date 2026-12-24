import Foundation
import Testing
@testable import HeadroomCore

@Suite struct RecentToolTests {
    @Test func readsTheCommandBehindAnInterpreter() {
        #expect(PathUsage.commands(path: "/opt/node", arguments: ["node", "/opt/homebrew/bin/npm", "install"]).contains("npm"))
        #expect(PathUsage.commands(path: "/opt/node", arguments: ["npm exec @playwright/mcp"]).contains("npm"))
        #expect(PathUsage.commands(path: "/bin/bash", arguments: ["/bin/bash", "-p", "/opt/homebrew/Library/Homebrew/brew.sh"]).contains("brew"))
        #expect(!PathUsage.commands(path: "/opt/node", arguments: ["node", "server.js"]).contains("npm"))
    }

    @Test func aToolThatJustStartedLocksItsCache() async throws {
        let home = TempHome()
        home.file(".yarn/x")
        home.file("Library/Caches/Yarn/x")
        // A long sleep with the name of the tool.
        try FileManager.default.createSymbolicLink(atPath: home.path + "/yarn", withDestinationPath: "/bin/sleep")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: home.path + "/yarn")
        process.arguments = ["30"]
        try process.run()
        defer { process.terminate() }
        #expect(PathUsage.read().blocker(of: home.path + "/Library/Caches/Yarn") == "yarn")
        #expect(PathUsage.read().blocker(of: home.path + "/Library/Caches/pip") != "yarn")
    }
}
