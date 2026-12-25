import Foundation
import HeadroomCore

enum Format {
    /// Decimal units, as in Finder.
    static func disk(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / 1e9
        if gigabytes >= 1 { return gigabytes.formatted(.number.precision(.fractionLength(0...1))) + " GB" }
        return (bytes / 1_000_000).formatted() + " MB"
    }

    /// Binary units, as in Activity Monitor.
    static func memory(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / Double(1 << 30)
        if gigabytes >= 1 { return gigabytes.formatted(.number.precision(.fractionLength(0...1))) + " GB" }
        return (bytes >> 20).formatted() + " MB"
    }

    static func percent(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...(value < 9.95 ? 1 : 0)))) + "%"
    }

    /// "today", "3 days ago", then "28 Nov", with the year once it is not this year.
    static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
        switch days {
        case ...0: return "today"
        case 1: return "yesterday"
        case 2..<7: return "\(days) days ago"
        default:
            let sameYear = calendar.isDate(date, equalTo: Date(), toGranularity: .year)
            return date.formatted(sameYear ? .dateTime.day().month() : .dateTime.day().month().year())
        }
    }

    static func path(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    /// Tells ten "node" processes apart: the script and the folder it runs in.
    static func detail(of item: ProcessItem) -> String? {
        var parts: [String] = []
        if ProcessRules.bundlePath(of: item.path) == nil {
            if let script = item.arguments.dropFirst().first(where: { !$0.hasPrefix("-") && !$0.isEmpty }) {
                parts.append(String((script as NSString).lastPathComponent.prefix(40)))
            }
            if let folder = item.workingFolder, folder != "/" { parts.append(path(folder)) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " in ")
    }
}
