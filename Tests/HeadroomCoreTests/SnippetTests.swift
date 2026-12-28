import Foundation
import Testing
@testable import HeadroomCore

struct SnippetTests {
    private let home = TempHome()
    private let name = "headroom-tests-" + UUID().uuidString

    private func fill(_ text: String, clipboard: String = "") -> Snippet.Filled {
        Snippet(name: "", text: text).filled(
            clipboard: { clipboard }, now: Date(timeIntervalSince1970: 1_798_313_400), locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "UTC")!)
    }

    @Test func fillsPlaceholders() {
        #expect(fill("On {date} at {time}").text == "On 26 Dec 2026 at 19:30")
        #expect(fill("{day} {date format=\"yyyy-MM-dd\"}").text == "Saturday 2026-12-26")
        #expect(fill("{date format=\"yyyy-MM-dd\" offset=\"+1M -2d\"}").text == "2027-01-24")
        #expect(fill("{uuid}").text.count == 36)
        // Unknown ones stay, so nothing gets lost.
        #expect(fill("{argument name=\"x\"} {} {Date}").text == "{argument name=\"x\"} {} {Date}")
    }

    @Test func putsTheCursorInPlace() {
        #expect(fill("Hi {cursor},\n🎉!") == .init(text: "Hi ,\n🎉!", back: 4))
        #expect(fill("{cursor}a{cursor}b") == .init(text: "ab", back: 2))
        // The clipboard is text, not a template.
        #expect(fill("<{clipboard}>", clipboard: "{cursor}{date}") == .init(text: "<{cursor}{date}>", back: 0))
    }

    @Test func savesAndImports() throws {
        let file = URL(filePath: home.path).appending(path: "a/snippets.json")
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var store = try SnippetStore(file: file, defaults: defaults)
        try store.save(Snippet(name: "Mail", text: "me@example.com", keyword: "!email"))
        let raycast = Data(#"[{"name":"Mail","text":"me@example.com","keyword":"!email"},{"name":"Sig","text":"Best,\nMe"},{"name":"Empty","text":""}]"#.utf8)
        #expect(try store.add(raycast: raycast) == 1)
        #expect(try store.add(raycast: raycast) == 0)
        #expect(defaults.stringArray(forKey: SnippetStore.keywordsKey) == ["!email"])
        var again = try SnippetStore(file: file, defaults: defaults)
        #expect(again.snippets == store.snippets && again.snippets.count == 2)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        var changed = again.snippets[0]
        changed.keyword = "!me"
        try again.save(changed)
        try again.delete(again.snippets[1].id)
        #expect(again.snippets == [changed] && defaults.stringArray(forKey: SnippetStore.keywordsKey) == ["!me"])
        // A broken file must not be taken for an empty one, or the next save would delete everything.
        try Data("oops".utf8).write(to: file)
        #expect(throws: (any Error).self) { try SnippetStore(file: file, defaults: defaults) }
    }

    @Test func ranksNames() {
        #expect(Match.rank("safari", in: "Safari") == 0)
        #expect(Match.rank("saf", in: "Safari") == 1)
        #expect(Match.rank("code", in: "Visual Studio Code") == 2)
        #expect(Match.rank("studio co", in: "Visual Studio Code") == 2)
        #expect(Match.rank("vsc", in: "Visual Studio Code") == 3)
        #expect(Match.rank("afar", in: "Safari") == 4)
        #expect(Match.rank("xyz", in: "Safari") == nil)
    }
}
