import Foundation
import Testing
@testable import HeadroomCore

@Suite struct AppRemovalTests {
    let home = TempHome()
    let slack: InstalledApp

    init() {
        home.file("Applications/Slack.app/Contents/MacOS/Slack")
        slack = InstalledApp(path: home.path + "/Applications/Slack.app", name: "Slack", bundleID: "com.tinyspeck.slackmacgap")
    }

    func find(_ others: [InstalledApp] = [], includePrivate: Bool = false) async -> [Leftover] {
        await AppRemoval.leftovers(of: slack, others: others, home: home.path, includePrivate: includePrivate)
    }
    func names(_ items: [Leftover]) -> Set<String> { Set(items.map { ($0.path as NSString).lastPathComponent }) }

    @Test func findsFilesWithItsIdentifierAndOnlyOffersOnesWithItsName() async {
        home.file("Library/Preferences/com.tinyspeck.slackmacgap.plist")
        home.file("Library/Preferences/ByHost/com.tinyspeck.slackmacgap.5B1E0C3E-0C1B-4E0B-9C6E-0C6B0C3E5B1E.plist")
        home.file("Library/Caches/com.tinyspeck.slackmacgap.ShipIt/x")
        home.file("Library/Saved Application State/com.tinyspeck.slackmacgap.savedState/x")
        home.file("Library/Application Support/Slack/data", kilobytes: 64)
        home.file("Library/Application Support/SlackBot/data")
        home.file("Library/Application Support/Notes/com.tinyspeck.slackmacgap/x")
        home.file("Library/Preferences/com.other.app.plist")
        let found = await find()
        #expect(names(found.filter(\.isSure)) == ["com.tinyspeck.slackmacgap.plist", "com.tinyspeck.slackmacgap.5B1E0C3E-0C1B-4E0B-9C6E-0C6B0C3E5B1E.plist", "com.tinyspeck.slackmacgap.ShipIt", "com.tinyspeck.slackmacgap.savedState"])
        #expect(names(found.filter { !$0.isSure }) == ["Slack"])
        #expect(found.last!.size >= 64 * 1024)
    }

    @Test func leavesTheFilesOfAnAppWithALongerIdentifier() async {
        home.file("Library/Caches/com.tinyspeck.slackmacgap/x")
        home.file("Library/Caches/com.tinyspeck.slackmacgap.beta/x")
        home.file("Library/Caches/com.tinyspeck.slackmacgap.beta.ShipIt/x")
        let beta = InstalledApp(path: "/Applications/Slack Beta.app", name: "Slack Beta", bundleID: "com.tinyspeck.slackmacgap.beta")
        #expect(names(await find([beta])) == ["com.tinyspeck.slackmacgap"])
    }

    /// Chrome for Testing is not in Applications, so nothing says whose file this is.
    @Test func aLongerIdentifierOfAnUnknownProgramIsNotTicked() async {
        home.file("Library/Preferences/com.tinyspeck.slackmacgap.for.testing.plist")
        let found = await find()
        #expect(found.count == 1 && !found[0].isSure)
    }

    @Test func asksWhenAnotherCopyUsesTheSameFiles() async {
        home.file("Library/Caches/com.tinyspeck.slackmacgap/x")
        let copy = InstalledApp(path: "/Applications/Slack 2.app", name: "Slack 2", bundleID: "com.tinyspeck.slackmacgap")
        let found = await find([copy, slack])
        #expect(found.count == 1 && !found[0].isSure)
    }

    @Test func privateFoldersNeedPermission() async {
        home.file("Library/Containers/com.tinyspeck.slackmacgap/x")
        #expect(await find().isEmpty)
        #expect(await find(includePrivate: true).count == 1)
    }

    @Test func aShortOrMissingIdentifierMatchesLittle() {
        let vendor = InstalledApp(path: "/Applications/X.app", name: "X", bundleID: "com.google")
        #expect(AppRemoval.owner(ofFile: "com.google.Chrome", app: vendor) == nil)
        #expect(AppRemoval.owner(ofFile: "X", app: vendor) == nil)
        #expect(AppRemoval.owner(ofFile: "anything", app: InstalledApp(path: "/a.app", name: "App", bundleID: nil)) == nil)
        let xcode = InstalledApp(path: "/Applications/Xcode.app", name: "Xcode", bundleID: "com.apple.dt.Xcode")
        #expect(AppRemoval.owner(ofFile: "com.apple.dt.Xcode.plist", app: xcode) == nil)
    }

    @Test func theGuardOpensOnlyForThisApp() {
        let mine = home.file("Library/Preferences/com.tinyspeck.slackmacgap.plist"), other = home.file("Library/Preferences/com.other.app.plist")
        let deep = home.file("Library/Application Support/Other/Slack/x")
        let messages = home.file("Library/Messages/Slack")
        #expect(PathGuard(home: home.path).check(mine) != .allowed)
        let open = PathGuard(home: home.path, removing: slack)
        #expect(open.check(mine) == .allowed)
        for path in [other, deep, (deep as NSString).deletingLastPathComponent, messages, home.path + "/Library/Preferences", home.path + "/Library/Application Support"] { #expect(open.check(path) != .allowed) }
    }

    @Test func movesTheAppAndWhatWasChosen() async throws {
        home.file("Library/Caches/com.tinyspeck.slackmacgap/x")
        let kept = home.file("Library/Application Support/Slack/data")
        let trash = home.path + "/trash"
        try FileManager.default.createDirectory(atPath: trash, withIntermediateDirectories: true)
        let trasher = Trasher(pathGuard: PathGuard(home: home.path, removing: slack)) { url in
            let to = URL(filePath: trash).appending(path: url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: to)
            return to
        }
        let identity = try #require(FileIdentity.read(slack.path))
        let outcome = AppRemoval.remove(slack, identity: identity, leftovers: await find().filter(\.isSure), with: trasher)
        #expect(outcome.failures.isEmpty && outcome.moved.count == 2)
        #expect(!FileManager.default.fileExists(atPath: slack.path))
        #expect(FileManager.default.fileExists(atPath: kept))
    }

    @Test func whenTheAppStaysItsFilesStay() async throws {
        let cache = home.file("Library/Caches/com.tinyspeck.slackmacgap/x")
        let trasher = Trasher(pathGuard: PathGuard(home: home.path, removing: slack)) { _ in throw CocoaError(.fileWriteNoPermission) }
        let identity = try #require(FileIdentity.read(slack.path))
        let outcome = AppRemoval.remove(slack, identity: identity, leftovers: await find(), with: trasher)
        #expect(outcome.moved.isEmpty && outcome.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: cache))
    }

    @Test func offersOnlyAppsThatCanGo() {
        #expect(InstalledApp.isRemovable(slack.path, home: home.path))
        #expect(!InstalledApp.isRemovable(slack.path, home: home.path, ownBundle: slack.path))
        for path in ["/System/Applications/Notes.app", "/Applications/Safari.app", "/Applications", "/Applications/Utilities/X.app"] { #expect(!InstalledApp.isRemovable(path)) }
    }
}
