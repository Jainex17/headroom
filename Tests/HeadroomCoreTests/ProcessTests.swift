import Foundation
import Testing
@testable import HeadroomCore

@Suite struct ProcessTests {
    func spawn(_ path: String, _ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        return process
    }

    func item(_ process: Process, start: UInt64? = nil, path: String = "/bin/sleep") -> ProcessItem {
        let pid = process.processIdentifier
        let id = ProcessID(pid: pid, start: start ?? ProcessTable.usage(pid)!.ri_proc_start_abstime)
        return ProcessItem(id: id, name: "sleep", path: path, arguments: [], workingFolder: nil, footprint: 0, cpu: 0)
    }

    @Test(arguments: [(false, SIGTERM), (true, SIGKILL)])
    func quitSendsTheRightSignal(force: Bool, signal: Int32) throws {
        let process = try spawn("/bin/sleep", ["30"])
        #expect(ProcessKiller.quit(item(process), force: force) == .sent)
        process.waitUntilExit()
        #expect(process.terminationReason == .uncaughtSignal)
        #expect(process.terminationStatus == signal)
    }

    @Test func reusedPidIsLeftAlone() throws {
        let process = try spawn("/bin/sleep", ["30"])
        defer { process.terminate() }
        #expect(ProcessKiller.quit(item(process, start: 1), force: true) == .alreadyGone)
        #expect(process.isRunning)
    }

    @Test func systemProcessesAreRefused() throws {
        let process = try spawn("/bin/sleep", ["30"])
        defer { process.terminate() }
        let system = item(process, path: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder")
        #expect(ProcessKiller.quit(system, force: true) == .refused)
        #expect(process.isRunning)
        #expect(!ProcessRules.canQuit(path: "/usr/bin/x", pid: getpid()))
        #expect(!ProcessRules.canQuit(path: "/sbin/launchd", pid: 1))
        #expect(!ProcessRules.isSystem(path: "/System/Applications/Notes.app/Contents/MacOS/Notes"))
    }

    @Test func helpersJoinTheirAppAndToolsCannotQuitTogether() {
        func make(_ pid: pid_t, _ path: String, _ size: UInt64, _ arguments: [String] = []) -> ProcessItem {
            ProcessItem(id: ProcessID(pid: pid, start: 1), name: ProcessRules.toolName(path: path, arguments: arguments),
                        path: path, arguments: arguments, workingFolder: nil, footprint: size, cpu: 0)
        }
        let chrome = "/Applications/Google Chrome.app/Contents"
        let groups = ProcessRules.group([
            make(90001, chrome + "/MacOS/Google Chrome", 100),
            make(90002, chrome + "/Frameworks/Helper.app/Contents/MacOS/Helper", 300),
            make(90003, "/opt/homebrew/bin/node", 150), make(90004, "/usr/local/bin/node", 50),
            make(90005, "/Users/x/.local/share/claude/versions/2.1.358", 10, ["claude"]),
            make(90006, "/usr/libexec/trustd", 5),
        ])
        #expect(groups.map(\.name) == ["Google Chrome", "node", "claude", ProcessRules.systemGroupName])
        #expect(groups[0].footprint == 400)
        #expect(groups.map(\.canQuit) == [true, false, false, false])
    }

    @Test func samplerReadsArgumentsMemoryAndCPU() async throws {
        let busy = try spawn("/bin/sh", ["-c", "while :; do :; done", "headroom-marker"])
        defer { busy.terminate() }
        let sampler = ProcessSampler()
        _ = await sampler.sample()
        try await Task.sleep(for: .seconds(1))
        let items = await sampler.sample().flatMap(\.items)
        let found = try #require(items.first { $0.id.pid == busy.processIdentifier })
        #expect(found.arguments.last == "headroom-marker")
        #expect(found.footprint > 0)
        #expect(found.cpu > 40 && found.cpu < 110)
    }

    @Test func statsAgreeWithTheCommandLine() throws {
        let memory = try #require(MemorySnapshot.read())
        #expect(memory.usedFraction > 0.1 && memory.usedFraction <= 1)
        let wired = UInt64(shell("vm_stat | awk '/wired down/ {gsub(/\\./,\"\"); print $4}'"))! * UInt64(getpagesize())
        #expect(abs(Double(memory.wired) - Double(wired)) < 500_000_000)

        let disk = try #require(DiskSnapshot.read())
        let free = UInt64(shell("df -k /System/Volumes/Data | awk 'NR==2 {print $4}'"))! * 1024
        #expect(disk.available + 2_000_000_000 > free)
        #expect(disk.available < disk.total)
    }
}
