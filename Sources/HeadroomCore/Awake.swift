import CSchedule
import Foundation

/// What the user can ask for in words: "2h", "until 5pm", "while Slack", "mon-fri 9:00-17:30".
public enum AwakeRequest: Equatable, Sendable {
    case until(Date)
    case whileRunning(String)
    case weekly(AwakeSchedule)

    public init?(_ text: String, now: Date = Date(), calendar: Calendar = .current) {
        var words = text.lowercased().replacing(",", with: " ").split(separator: " ").map(String.init)
        while let first = words.first, ["awake", "coffee", "caffeinate", "keep", "schedule", "for"].contains(first) { words.removeFirst() }
        guard let first = words.first else { return nil }
        let rest = words.dropFirst().joined(separator: " ")
        if first == "while" {
            guard !rest.isEmpty else { return nil }
            self = .whileRunning(rest)
        } else if let seconds = Self.duration(words.joined()) {
            self = .until(now.addingTimeInterval(seconds))
        } else if let schedule = AwakeSchedule(words: words) {
            self = .weekly(schedule)
        } else if let minute = Self.time(first == "until" || first == "till" ? rest.replacing(" ", with: "") : words.joined()) {
            // A time that has passed today means tomorrow.
            let parts = DateComponents(hour: minute / 60, minute: minute % 60)
            guard let date = calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime) else { return nil }
            self = .until(date)
        } else {
            return nil
        }
    }

    /// "90m", "1h30m", "1.5h", "2hours". At most a week.
    static func duration(_ text: String) -> TimeInterval? {
        guard let match = text.wholeMatch(of: /(?:(\d+(?:\.\d+)?)h(?:ours?|rs?)?)?(?:(\d+)m(?:in(?:ute)?s?)?)?(?:(\d+)s(?:ec(?:ond)?s?)?)?/) else { return nil }
        let seconds = (match.1.flatMap { Double($0) } ?? 0) * 3600 + (match.2.flatMap { Double($0) } ?? 0) * 60 + (match.3.flatMap { Double($0) } ?? 0)
        return seconds > 0 && seconds <= 7 * 86400 ? seconds : nil
    }

    /// Minutes after midnight for "17:30", "5pm" or "5:30pm". A bare number only counts inside a range.
    static func time(_ text: String, bare: Bool = false) -> Int? {
        guard let match = text.wholeMatch(of: /(\d{1,2})(?:[:.](\d{2}))?(am|pm)?/), var hour = Int(match.1) else { return nil }
        guard bare || match.2 != nil || match.3 != nil else { return nil }
        let minute = match.2.flatMap { Int($0) } ?? 0
        if let half = match.3 {
            guard 1...12 ~= hour else { return nil }
            hour = hour % 12 + (half == "pm" ? 12 : 0)
        }
        return hour < 24 && minute < 60 ? hour * 60 + minute : nil
    }
}

/// Keeps the Mac awake at the same time every week. The menu bar part reads `saved`.
public struct AwakeSchedule: Equatable, Hashable, Sendable {
    /// Bit 0 is Sunday.
    public var days: Int
    public var from: Int
    public var to: Int
    public var paused = false

    public init?(saved: String) {
        var schedule = HRSchedule()
        guard hr_schedule_read(saved, &schedule) else { return nil }
        (days, from, to, paused) = (Int(schedule.days), Int(schedule.from), Int(schedule.to), schedule.paused)
    }

    public var saved: String { "\(days) \(from) \(to) \(paused ? 1 : 0)" }

    private static let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    /// Days, then a range of times.
    init?(words: [String]) {
        guard let start = words.firstIndex(where: { $0.first?.isNumber == true || $0 == "from" }) else { return nil }
        var days = 0
        for word in words[..<start] where word != "and" && word != "every" && word != "on" {
            if ["day", "daily"].contains(word) { days = 127; continue }
            if word.hasPrefix("weekday") { days |= 0b0111110; continue }
            if word.hasPrefix("weekend") { days |= 0b1000001; continue }
            let ends = word.split(separator: "-").map { part in Self.names.firstIndex { part.hasPrefix($0) } }
            guard let first = ends.first ?? nil, let last = ends.last ?? nil, ends.count <= 2 else { return nil }
            var day = first
            days |= 1 << day
            while day != last {
                day = (day + 1) % 7
                days |= 1 << day
            }
        }
        let times = words[start...].joined().replacing("from", with: "").replacing("to", with: "-").replacing("–", with: "-").split(separator: "-")
        guard days != 0, times.count == 2, let from = AwakeRequest.time(String(times[0]), bare: true), let to = AwakeRequest.time(String(times[1]), bare: true), from != to
        else { return nil }
        (self.days, self.from, self.to) = (days, from, to)
    }

    private var c: HRSchedule { HRSchedule(days: Int32(days), from: Int32(from), to: Int32(to), paused: paused) }

    public func covers(_ date: Date, calendar: Calendar = .current) -> Bool {
        let now = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        return hr_schedule_covers(c, Int32(now.weekday! - 1), Int32(now.hour! * 60 + now.minute!))
    }

    /// "Mon, Tue, Wed 09:00 to 17:00"
    public var label: String {
        func time(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }
        let named: String = switch days {
        case 127: "Every day"
        case 0b0111110: "Weekdays"
        case 0b1000001: "Weekends"
        default: [1, 2, 3, 4, 5, 6, 0].filter { days >> $0 & 1 == 1 }.map { Self.names[$0].capitalized }.joined(separator: ", ")
        }
        return "\(named) \(time(from)) to \(time(to))"
    }
}
