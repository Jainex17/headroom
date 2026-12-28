import Foundation

/// A text the user needs often. Typing the keyword in any app can replace it with the text.
public struct Snippet: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var text: String
    public var keyword: String

    public init(name: String, text: String, keyword: String = "") {
        (self.name, self.text, self.keyword) = (name, text, keyword)
    }

    /// Text to insert, and how many characters the cursor goes back from its end.
    public struct Filled: Equatable, Sendable {
        public var text: String
        public var back = 0
    }

    /// Replaces {clipboard}, {date}, {time}, {datetime}, {day}, {uuid} and {cursor}, written as in Raycast.
    /// Dates can have a format and an offset: {date format="yyyy-MM-dd" offset="+2d"}. Anything else stays as it is.
    public func filled(clipboard: () -> String, now: Date = Date(), locale: Locale = .current, timeZone: TimeZone = .current) -> Filled {
        // The place of the cursor is found before the clipboard goes in, because that can hold any text.
        var parts: [String] = [""]
        var last = text.startIndex
        for match in text.matches(of: /\{(clipboard|date|time|datetime|day|uuid|cursor)((?:\s+[a-z]+="[^"]*")*)\s*\}/) {
            parts[parts.count - 1] += text[last..<match.range.lowerBound]
            last = match.range.upperBound
            var options: [Substring: Substring] = [:]
            for option in match.2.matches(of: /([a-z]+)="([^"]*)"/) { options[option.1] = option.2 }
            let date = Self.move(now, by: String(options["offset"] ?? ""))
            func write(_ day: Date.FormatStyle.DateStyle, _ time: Date.FormatStyle.TimeStyle) -> String {
                if let format = options["format"] {
                    let formatter = DateFormatter()
                    (formatter.locale, formatter.timeZone, formatter.dateFormat) = (locale, timeZone, String(format))
                    return formatter.string(from: date)
                }
                return date.formatted(Date.FormatStyle(date: day, time: time, locale: locale, timeZone: timeZone))
            }
            switch match.1 {
            case "clipboard": parts[parts.count - 1] += clipboard()
            case "date": parts[parts.count - 1] += write(.abbreviated, .omitted)
            case "time": parts[parts.count - 1] += write(.omitted, .shortened)
            case "datetime": parts[parts.count - 1] += write(.abbreviated, .shortened)
            case "day": parts[parts.count - 1] += date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.wide))
            case "uuid": parts[parts.count - 1] += UUID().uuidString
            // Only the first one counts.
            default: if parts.count == 1 { parts.append("") }
            }
        }
        parts[parts.count - 1] += text[last...]
        return Filled(text: parts.joined(), back: parts.count > 1 ? parts[1].count : 0)
    }

    /// "+2d", "-1h", "+3M +1y". m is minutes and M is months.
    private static func move(_ date: Date, by offset: String) -> Date {
        let units: [Substring: Calendar.Component] = ["m": .minute, "h": .hour, "d": .day, "w": .weekOfYear, "M": .month, "y": .year]
        return offset.matches(of: /([+-]?\d+)\s*([mhdwMy])/).reduce(date) { date, match in
            guard let unit = units[match.2], let count = Int(match.1) else { return date }
            return Calendar.current.date(byAdding: unit, value: count, to: date) ?? date
        }
    }
}

/// The snippets, in one file that only the user can read.
public struct SnippetStore {
    public static let file = SupportFolder.url.appending(path: "snippets.json")
    /// Settings the menu bar part watches, so it does not have to read the file.
    public static let keywordsKey = "snippetKeywords"

    private let file: URL
    private let defaults: UserDefaults
    public private(set) var snippets: [Snippet]

    public init(file: URL = SnippetStore.file, defaults: UserDefaults = .standard) throws {
        self.file = file
        self.defaults = defaults
        let exists = FileManager.default.fileExists(atPath: file.path)
        snippets = exists ? try JSONDecoder().decode([Snippet].self, from: Data(contentsOf: file)) : []
    }

    public mutating func save(_ snippet: Snippet) throws {
        var all = snippets
        if let place = all.firstIndex(where: { $0.id == snippet.id }) { all[place] = snippet } else { all.append(snippet) }
        try write(all)
    }

    public mutating func delete(_ id: UUID) throws { try write(snippets.filter { $0.id != id }) }

    /// Adds what is new from Raycast's "Export Snippets" file and tells how many that were.
    public mutating func add(raycast data: Data) throws -> Int {
        struct Entry: Decodable { let name: String?, title: String?, text: String?, keyword: String? }
        let known = Set(snippets.map { [$0.keyword, $0.text] })
        let new = try JSONDecoder().decode([Entry].self, from: data).compactMap { entry -> Snippet? in
            guard let text = entry.text, !text.isEmpty, !known.contains([entry.keyword ?? "", text]) else { return nil }
            return Snippet(name: entry.name ?? entry.title ?? String(text.prefix(40)), text: text, keyword: entry.keyword ?? "")
        }
        try write(snippets + new)
        return new.count
    }

    private mutating func write(_ all: [Snippet]) throws {
        let files = FileManager.default
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // The rights are set before the text is in the place where others look.
        let fresh = file.appendingPathExtension("new")
        try? files.removeItem(at: fresh)
        guard files.createFile(atPath: fresh.path, contents: try encoder.encode(all), attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        guard rename(fresh.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        snippets = all
        defaults.set(all.map(\.keyword).filter { !$0.isEmpty }, forKey: Self.keywordsKey)
    }
}

/// How well a name fits what was typed. Used by the app list and the snippets.
public enum Match {
    /// 0 is best. Nil when it does not fit.
    public static func rank(_ search: String, in name: String) -> Int? {
        let search = search.lowercased().trimmingCharacters(in: .whitespaces), name = name.lowercased()
        if search.isEmpty || name == search { return 0 }
        if name.hasPrefix(search) { return 1 }
        let words = name.split { !$0.isLetter && !$0.isNumber }
        if name.contains(" " + search) || words.contains(where: { $0.hasPrefix(search) }) { return 2 }
        // "vsc" finds Visual Studio Code.
        if String(words.compactMap(\.first)).hasPrefix(search) { return 3 }
        return name.contains(search) ? 4 : nil
    }
}
