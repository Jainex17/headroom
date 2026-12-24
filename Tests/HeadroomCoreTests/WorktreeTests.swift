import Foundation
import Testing
@testable import HeadroomCore

/// A remote, a main checkout in ~/work/app and worktrees in ~/.t3/worktrees/app, like agents make them.
private final class Repo {
    let home = TempHome()
    var main: String { home.path + "/work/app" }

    init() {
        home.file("seed/README")
        run("""
            git init -q -b main seed && git -C seed add . && git -C seed commit -qm one && git clone -q --bare seed remote.git
            mkdir -p work && git clone -q remote.git work/app && rm -rf seed
            printf 'scratchpad\\n.env\\nnode_modules\\n' >> work/app/.git/info/exclude
            """)
    }

    @discardableResult
    func run(_ script: String) -> String {
        shell("""
            cd '\(home.path)'; export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
            { \(script)
            } 2>&1
            """)
    }

    /// A worktree with one commit of its own.
    func worktree(_ name: String, commit: Bool = true) -> String {
        run("git -C work/app worktree add -q -b \(name) ../../.t3/worktrees/app/\(name) origin/main")
        let path = home.path + "/.t3/worktrees/app/\(name)"
        if commit { run("cd '\(path)' && echo \(name) > \(name).txt && git add . && git commit -qm \(name)") }
        return path
    }

    func merge(_ name: String, squash: Bool = false) {
        run("""
            cd work/app && git merge -q \(squash ? "--squash" : "--no-ff --no-edit") \(name) && \(squash ? "git commit -qm squashed &&" : "") git push -q origin main && git fetch -q
            """)
    }

    func makeOld(_ name: String) { run("touch -t 202601010000 work/app/.git/worktrees/\(name)/logs/HEAD") }

    func find() async -> [CleanupItem] {
        await CleanupFinder(home: home.path, ownBundleID: "x", includeDownloads: false, minimum: 1).find(running: [], usage: PathUsage.read())
    }
}

private func reason(_ path: String) -> String? {
    guard let worktree = Worktree(at: path) else { return "not a worktree" }
    if case .keep(let reason) = worktree.inspect() { return reason }
    return nil
}

@Suite struct WorktreeTests {
    @Test(arguments: [false, true])
    func offersAMergedWorktree(squash: Bool) async throws {
        let repo = Repo()
        let path = repo.worktree("done")
        #expect(reason(path) == "This worktree has work that is not merged.")
        repo.merge("done", squash: squash)
        #expect(reason(path) == nil)
        #expect(await repo.find().isEmpty, "Used a moment ago")
        repo.makeOld("done")
        let item = try #require(await repo.find().first)
        #expect(item.path == path)
        #expect(item.title == "done")
        #expect(item.safety == .finishedWorktree)
        #expect(item.onlyHere.isEmpty)
        #expect(item.isOneClickSafe)
        repo.home.file(".t3/worktrees/app/done/scratchpad/notes")
        #expect(await repo.find().first?.isOneClickSafe == false, "Notes that exist only there need a look")
        #expect(item.checks.contains("Its work is already in origin/main"))
        #expect(PathGuard(home: repo.home.path).check(path) == .allowed)
    }

    @Test func theTrialMergeLeavesNoObjectsBehind() {
        let repo = Repo()
        let path = repo.worktree("one")
        let other = repo.worktree("two")
        repo.merge("two")
        let before = repo.run("find work/app/.git -type f | sort | xargs shasum")
        #expect(reason(path) == "This worktree has work that is not merged.")
        #expect(reason(other) == nil)
        #expect(repo.run("find work/app/.git -type f | sort | xargs shasum") == before)
    }

    @Test func keepsWorktreesWithWorkInThem() {
        let repo = Repo()
        let path = repo.worktree("busy", commit: false)
        #expect(reason(path) == nil)

        repo.run("echo x > '\(path)/new.txt'")
        #expect(reason(path) == "This worktree has uncommitted files.")
        repo.run("rm '\(path)/new.txt'; echo x >> '\(path)/README'")
        #expect(reason(path) == "This worktree has uncommitted files.")
        repo.run("git -C '\(path)' add .")
        #expect(reason(path) == "This worktree has uncommitted files.")
        repo.run("git -C '\(path)' reset -q --hard")
        #expect(reason(path) == nil)

        repo.run("git -C work/app worktree lock '\(path)'")
        #expect(reason(path) == "Git has locked this worktree.")
        repo.run("git -C work/app worktree unlock '\(path)'")

        repo.run("cd '\(path)' && git checkout -q --detach && echo y > y && git add y && git commit -qm y")
        #expect(reason(path) == "This worktree has commits that are on no branch.")
    }

    @Test func namesIgnoredFilesThatExistOnlyThere() throws {
        let repo = Repo()
        let path = repo.worktree("notes", commit: false)
        repo.run("""
            echo same > work/app/.env; echo same > '\(path)/.env'; mkdir -p '\(path)/scratchpad' '\(path)/node_modules'
            echo a > '\(path)/scratchpad/a'; echo b > '\(path)/node_modules/b'
            """)
        func onlyHere() -> [String] {
            guard case .finished(let report)? = Worktree(at: path)?.inspect() else { return ["kept"] }
            return report.onlyHere.sorted()
        }
        #expect(onlyHere() == ["scratchpad/"])
        repo.run("echo changed > '\(path)/.env'")
        #expect(onlyHere() == [".env", "scratchpad/"])
    }

    @Test func aMainCheckoutOrACopyIsNotAWorktree() {
        let repo = Repo()
        let path = repo.worktree("real")
        repo.run("cp -R '\(path)' .t3/copy; mkdir .secret; echo x > .secret/key")
        #expect(Worktree(at: path) != nil)
        #expect(Worktree(at: repo.main) == nil)
        #expect(Worktree(at: repo.home.path + "/.t3/copy") == nil)
        let guardian = PathGuard(home: repo.home.path)
        for folder in [".t3/copy", ".t3/worktrees/app", ".t3", ".secret", ".t3/worktrees/app/real/README"] {
            #expect(guardian.check(repo.home.path + "/" + folder) != .allowed, "\(folder)")
        }
    }

    /// The list can be old. Work that arrived since then must stop the removal.
    @Test func trashChecksTheWorktreeAgain() {
        let repo = Repo()
        let path = repo.worktree("late")
        repo.merge("late")
        let target = URL(fileURLWithPath: repo.home.path + "/bin")
        let trasher = Trasher(pathGuard: PathGuard(home: repo.home.path)) { url in
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
        let request = TrashRequest(path: path, identity: FileIdentity.read(path)!)
        repo.run("echo x > '\(path)/late2.txt'")
        #expect(trasher.trash([request]).failures.first?.reason == "This worktree has uncommitted files.")
        repo.run("rm '\(path)/late2.txt'")
        #expect(trasher.trash([request]).moved == [path])
        #expect(repo.run("git -C work/app rev-parse --verify -q late").count == 40, "The branch stays")

        // Putting the folder back makes it work again.
        repo.run("mv bin '\(path)'")
        #expect(reason(path) == nil)
    }
}
