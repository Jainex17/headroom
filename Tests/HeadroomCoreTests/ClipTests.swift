import Foundation
import Testing
@testable import HeadroomCore

struct ClipTests {
    private let home = TempHome()
    private var folder: URL { URL(filePath: home.path).appending(path: "clipboard") }

    private func text(_ text: String, _ extra: ClipContent.Item = [:]) -> ClipContent {
        ClipContent([extra.merging([ClipContent.text: Data(text.utf8)]) { $1 }])!
    }

    /// The start of a PNG file is enough to read its size.
    private func png(width: UInt8, height: UInt8, filler: Int = 0) -> Data {
        Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, width, 0, 0, 0, height]) + Data(count: filler)
    }

    @Test func recognizesWhatWasCopied() {
        #expect(text("  hello\n\tthere ").kind == .text)
        #expect(text("  hello\n\tthere ").title == "hello there")
        #expect(text("https://example.com/a?b=c\n").kind == .link)
        #expect(text("see https://example.com").kind == .text)
        #expect(text("https://").kind == .text)

        let image = ClipContent([[ClipContent.png: png(width: 12, height: 34)]])
        #expect(image?.kind == .image)
        #expect(image?.title == "Image 12 × 34")

        #expect(ClipContent([]) == nil)
        #expect(ClipContent([[:]]) == nil)
        #expect(ClipContent([[ClipContent.text: Data(" \n".utf8)]]) == nil)
    }

    @Test func keepsOnlyTheUsefulPartOfFilesAndText() {
        let files = ["/tmp/one two.txt", "/tmp/b"].map { path in
            [ClipContent.file: URL(filePath: path).dataRepresentation, ClipContent.text: Data("name".utf8), ClipContent.png: Data(count: 9)]
        }
        let content = ClipContent(files)
        #expect(content?.kind == .files)
        #expect(content?.title == "one two.txt and 1 more")
        #expect(content?.plain == "/tmp/one two.txt\n/tmp/b")
        #expect(content?.items.allSatisfy { $0.count == 1 } == true)

        let office = text("total", ["public.rtf": Data("{}".utf8), ClipContent.png: Data(count: 9)])
        #expect(office.items == [[ClipContent.text: Data("total".utf8), "public.rtf": Data("{}".utf8)]])
    }

    @Test func refusesHugeCopies() {
        #expect(ClipContent([[ClipContent.png: png(width: 1, height: 1, filler: ClipContent.limit)]]) == nil)
    }

    @Test func givesBackWhatWasSaved() throws {
        let store = try ClipStore(folder: folder)
        let rich = text("bold 'quoted' 🎉", ["public.html": Data("<b>bold</b>".utf8)])
        try store.add(rich, app: "com.apple.Notes")
        let clip = try #require(try store.clips().first)
        #expect(clip.app == "com.apple.Notes")
        #expect(try store.items(of: clip.id) == rich.items)
        #expect(try store.plainText(of: clip.id) == "bold 'quoted' 🎉")
        #expect(try store.plainText(of: clip.id, limit: 4) == "bold")
    }

    @Test func movesARepeatedCopyToTheTop() throws {
        let store = try ClipStore(folder: folder)
        for (second, word) in ["one", "two", "one"].enumerated() {
            try store.add(text(word), app: nil, date: Date(timeIntervalSince1970: 1000 + Double(second)))
        }
        #expect(try store.clips().map(\.title) == ["one", "two"])
        let last = try #require(try store.clips().last)
        try store.moveToTop(last.id)
        #expect(try store.clips().map(\.title) == ["two", "one"])
    }

    @Test func findsClips() throws {
        let store = try ClipStore(folder: folder)
        for word in ["Total 100%", "total 100 rupees", "snake_case", "snakeXcase"] { try store.add(text(word), app: nil) }
        try store.add(ClipContent([[ClipContent.png: png(width: 5, height: 6)]])!, app: nil)
        #expect(try store.clips(matching: "100%").map(\.title) == ["Total 100%"])
        #expect(try store.clips(matching: "rupees TOTAL").map(\.title) == ["total 100 rupees"])
        #expect(try store.clips(matching: "e_c").map(\.title) == ["snake_case"])
        #expect(try store.clips(matching: "image").map(\.kind) == [.image])
        #expect(try store.clips(matching: "' OR 1 --").isEmpty)
    }

    @Test func dropsTheOldestClips() throws {
        var limits = ClipStore.Limits()
        limits.count = 3
        limits.days = 1
        limits.bytes = 1000
        let store = try ClipStore(folder: folder, limits: limits)
        let start = Date(timeIntervalSince1970: 1_000_000)
        for number in 0..<5 { try store.add(text("\(number)"), app: nil, date: start + Double(number)) }
        #expect(try store.clips().map(\.title) == ["4", "3", "2"])
        try store.add(text(String(repeating: "x", count: 998)), app: nil, date: start + 10)
        #expect(try store.clips().count == 3)
        try store.add(text("yy"), app: nil, date: start + 11)
        #expect(try store.clips().map(\.bytes) == [2, 998])
        try store.add(text("later"), app: nil, date: start + 200_000)
        #expect(try store.clips().map(\.title) == ["later"])
    }

    @Test func leavesNothingBehindAfterDeleting() throws {
        let store = try ClipStore(folder: folder)
        try store.add(text("a secret word"), app: nil)
        try store.add(text("keep"), app: nil)
        let secret = try #require(try store.clips(matching: "secret").first)
        try store.delete(secret.id)
        #expect(try store.clips().map(\.title) == ["keep"])
        #expect(try store.items(of: secret.id).isEmpty)
        let file = folder.appending(path: "history.db")
        #expect(try Data(contentsOf: file).range(of: Data("secret".utf8)) == nil)
        try store.deleteAll()
        #expect(try store.clips().isEmpty)
    }

    @Test func onlyTheUserCanReadTheFile() throws {
        _ = try ClipStore(folder: folder)
        func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        #expect(try mode(folder) == 0o700)
        #expect(try mode(folder.appending(path: "history.db")) == 0o600)
    }

    @Test func twoProgramsCanUseItTogether() throws {
        let writer = try ClipStore(folder: folder), reader = try ClipStore(folder: folder)
        try writer.add(text("new"), app: nil)
        #expect(try reader.clips().map(\.title) == ["new"])
    }
}
