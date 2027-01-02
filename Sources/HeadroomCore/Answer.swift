import Foundation

/// Answers a sum, a change of units or a time in another place, without the internet.
public struct Answer: Equatable, Sendable {
    /// To read, such as "1,200 km".
    public let text: String
    /// To paste into a cell or a calculator, such as "1200".
    public let copy: String

    /// Nil for everything that is not a complete question, so a normal search is not disturbed.
    public init?(_ search: String, now: Date = Date(), locale: Locale = .current, timeZone: TimeZone = .current) {
        let text = search.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "=?"))).lowercased()
        guard text.count >= 3, text.count <= 200 else { return nil }
        guard let found = Self.time(text, now, locale, timeZone) ?? Self.units(text, locale) ?? Self.sum(text, locale) else { return nil }
        self = found
    }

    private init(text: String, copy: String) { (self.text, self.copy) = (text, copy) }

    /// Twelve digits, so 0.1 + 0.2 is 0.3.
    private init?(_ value: Double, unit: String = "", digits: Int = 12, _ locale: Locale) {
        guard value.isFinite, abs(value) < 1e15 else { return nil }
        let rounded = value == 0 ? 0 : Double(String(format: "%.\(digits)g", value)) ?? value
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...10))
        text = rounded.formatted(style.locale(locale)) + (unit.isEmpty ? "" : " " + unit)
        copy = rounded.formatted(style.locale(Locale(identifier: "en_US_POSIX")).grouping(.never))
    }

    // MARK: Sums

    private static func sum(_ text: String, _ locale: Locale) -> Answer? {
        if let match = text.wholeMatch(of: /(.+?)\s*%\s*(off|of|on)\s+(.+)/), let part = Sum.value(String(match.1)), let whole = Sum.value(String(match.3)) {
            return Answer(match.2 == "off" ? whole * (1 - part / 100) : match.2 == "on" ? whole * (1 + part / 100) : whole * part / 100, locale)
        }
        // A number alone needs no answer, and neither does "7-zip".
        guard text.dropFirst().contains(where: { "+-*/^x×÷%".contains($0) }) else { return nil }
        // Dates and phone numbers.
        guard text.wholeMatch(of: /\d+(-\d+){2,}/) == nil else { return nil }
        return Sum.value(text).flatMap { Answer($0, locale) }
    }

    /// + - * / ^ and brackets. "150 + 20%" adds a fifth of 150.
    private struct Sum {
        private var rest: Substring
        private var depth = 0

        static func value(_ text: String) -> Double? {
            var sum = Sum(rest: Substring(text.filter { $0 != " " && $0 != "\u{a0}" }))
            guard let value = sum.additions(), sum.rest.isEmpty, value.isFinite else { return nil }
            return value
        }

        private mutating func take(_ characters: String) -> Character? {
            guard let first = rest.first, characters.contains(first) else { return nil }
            rest.removeFirst()
            return first
        }

        private mutating func additions() -> Double? {
            guard var value = products()?.value else { return nil }
            while let sign = take("+-−") {
                guard let next = products() else { return nil }
                let change = next.isPercent ? value * next.value : next.value
                value = sign == "+" ? value + change : value - change
            }
            return value
        }

        private mutating func products() -> (value: Double, isPercent: Bool)? {
            guard var (value, isPercent) = power() else { return nil }
            while let sign = take("*/x×÷") {
                guard let next = power() else { return nil }
                value = "*x×".contains(sign) ? value * next.value : value / next.value
                isPercent = false
            }
            return (value, isPercent)
        }

        private mutating func power() -> (value: Double, isPercent: Bool)? {
            let negative = take("-−") != nil
            guard var value = number() else { return nil }
            if take("^") != nil {
                guard depth < 50 else { return nil }
                depth += 1
                guard let exponent = power() else { return nil }
                value = pow(value, exponent.value)
            }
            let isPercent = take("%") != nil
            return ((negative ? -value : value) / (isPercent ? 100 : 1), isPercent)
        }

        private mutating func number() -> Double? {
            if take("(") != nil {
                depth += 1
                guard depth < 50, let value = additions(), take(")") != nil else { return nil }
                return value
            }
            let digits = rest.prefix { $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }
            guard digits.contains(where: \.isNumber) else { return nil }
            rest.removeFirst(digits.count)
            // A comma only groups digits: 1,200 or 1,20,000. "1,5" could mean two things, so it is no number.
            if digits.contains(",") {
                let whole = digits.prefix { $0 != "." }.split(separator: ",", omittingEmptySubsequences: false)
                guard whole.first?.isEmpty == false, whole.last?.count == 3, whole.dropFirst().allSatisfy({ $0.count == 2 || $0.count == 3 }) else { return nil }
            }
            return Double(digits.filter { $0 != "," })
        }
    }

    // MARK: Units

    private static func units(_ text: String, _ locale: Locale) -> Answer? {
        guard let match = text.wholeMatch(of: /(-?[\d.,]+)\s*([^\s\d][^\s]*(?:\s(?:ft|feet|m|meters|metres|miles|km|oz|ounces))?)\s+(?:to|in|as)\s+(.+)/), let value = Sum.value(String(match.1)),
            let from = unit(String(match.2)), let to = unit(String(match.3)), from.kind == to.kind else { return nil }
        let base = (value + from.shift) * from.factor
        return Answer(base / to.factor - to.shift, unit: to.names[0], digits: 7, locale)
    }

    private enum Kind { case length, mass, temperature, volume, speed, data, time, area, energy }

    /// The first name is the one in the answer. The value in the base unit is (value + shift) * factor.
    private struct Unit {
        let kind: Kind, factor: Double, names: [String]
        var shift = 0.0
        init(_ kind: Kind, _ factor: Double, _ names: String..., shift: Double = 0) { (self.kind, self.factor, self.names, self.shift) = (kind, factor, names, shift) }
    }

    private static func unit(_ name: String) -> Unit? {
        let name = name.trimmingCharacters(in: .whitespaces)
        func find(_ name: String) -> Unit? { all.first { $0.names.contains { $0.lowercased() == name } } }
        return find(name) ?? (name.count > 3 && name.hasSuffix("s") ? find(String(name.dropLast())) : nil)
    }

    /// The exact values. Those in Foundation are rounded, and 100 km/h came out wrong in the fifth digit.
    private static let all: [Unit] = [
        Unit(.length, 0.001, "mm", "millimeter", "millimetre"), Unit(.length, 0.01, "cm", "centimeter", "centimetre"), Unit(.length, 1, "m", "meter", "metre"), Unit(.length, 1000, "km", "kilometer", "kilometre", "kms"),
        Unit(.length, 0.0254, "in", "inch", "inches", "\""), Unit(.length, 0.3048, "ft", "foot", "feet", "'"), Unit(.length, 0.9144, "yd", "yard"), Unit(.length, 1609.344, "mi", "mile"), Unit(.length, 1852, "nmi", "nautical mile"),
        Unit(.mass, 1e-6, "mg", "milligram"), Unit(.mass, 0.001, "g", "gram"), Unit(.mass, 1, "kg", "kilogram", "kilo", "kgs"), Unit(.mass, 1000, "t", "tonne"),
        Unit(.mass, 0.45359237, "lb", "lbs", "pound"), Unit(.mass, 0.028349523125, "oz", "ounce"), Unit(.mass, 6.35029318, "st", "stone"),
        Unit(.temperature, 1, "°C", "c", "celsius", shift: 273.15), Unit(.temperature, 5.0 / 9, "°F", "f", "fahrenheit", shift: 459.67), Unit(.temperature, 1, "K", "kelvin"),
        Unit(.volume, 0.001, "ml", "milliliter", "millilitre"), Unit(.volume, 1, "l", "liter", "litre"), Unit(.volume, 0.2365882365, "cups", "cup"), Unit(.volume, 0.01478676478125, "tbsp", "tablespoon"),
        Unit(.volume, 0.00492892159375, "tsp", "teaspoon"), Unit(.volume, 0.0295735295625, "fl oz", "floz", "fl ounce"), Unit(.volume, 0.473176473, "pt", "pint"), Unit(.volume, 0.946352946, "qt", "quart"), Unit(.volume, 3.785411784, "gal", "gallon"),
        Unit(.speed, 1 / 3.6, "km/h", "kmh", "kph"), Unit(.speed, 0.44704, "mph"), Unit(.speed, 1, "m/s"), Unit(.speed, 1852.0 / 3600, "knots", "knot", "kn"),
        Unit(.data, 1, "B", "byte"), Unit(.data, 1e3, "KB", "kilobyte"), Unit(.data, 1e6, "MB", "megabyte"), Unit(.data, 1e9, "GB", "gigabyte"), Unit(.data, 1e12, "TB", "terabyte"),
        Unit(.data, 1024, "KiB"), Unit(.data, 1_048_576, "MiB"), Unit(.data, 1_073_741_824, "GiB"), Unit(.data, 1_099_511_627_776, "TiB"),
        Unit(.time, 0.001, "ms", "millisecond"), Unit(.time, 1, "seconds", "s", "sec", "second"), Unit(.time, 60, "minutes", "min", "mins", "minute"), Unit(.time, 3600, "hours", "h", "hr", "hrs", "hour"),
        Unit(.time, 86_400, "days", "d", "day"), Unit(.time, 604_800, "weeks", "wk", "week"),
        Unit(.area, 1, "m²", "sqm", "m2", "square m", "square meter"), Unit(.area, 0.09290304, "ft²", "sqft", "ft2", "square feet", "square ft"), Unit(.area, 1e6, "km²", "sqkm", "km2", "square km"),
        Unit(.area, 4046.8564224, "acres", "acre"), Unit(.area, 10_000, "ha", "hectare"),
        Unit(.energy, 4.184, "kcal", "calorie", "cal"), Unit(.energy, 1, "kJ"), Unit(.energy, 3600, "kWh"),
    ]

    // MARK: Times

    /// "3pm pst in ist", "15:30 in london" and "time in tokyo".
    private static func time(_ text: String, _ now: Date, _ locale: Locale, _ local: TimeZone) -> Answer? {
        guard let match = text.wholeMatch(of: /(?:(now|time)|(\d{1,2})(?::(\d{2}))?\s*(am|pm)?)(?:\s+(.+?))??\s+(?:in|to)\s+(.+)/), let to = zone(String(match.6)) else { return nil }
        let from = match.5.map { zone(String($0)) } ?? local
        guard let from else { return nil }
        var date = now
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = from
        if match.1 == nil {
            // "3 in" says nothing about a time.
            guard var hour = match.2.flatMap({ Int($0) }), match.3 != nil || match.4 != nil || match.5 != nil else { return nil }
            let minute = match.3.flatMap { Int($0) } ?? 0
            if let half = match.4 {
                guard 1...12 ~= hour else { return nil }
                hour = hour % 12 + (half == "pm" ? 12 : 0)
            }
            guard hour < 24, minute < 60, let set = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now) else { return nil }
            date = set
        }
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: to)).replacing("\u{202f}", with: " ")
        // The day there, against the day in the place the question starts from.
        var there = Calendar(identifier: .gregorian)
        there.timeZone = to
        func day(_ calendar: Calendar) -> Int {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
        }
        let step = day(there) - day(calendar)
        return Answer(text: time + (step > 0 ? ", next day" : step < 0 ? ", day before" : ""), copy: time)
    }

    private static func zone(_ name: String) -> TimeZone? {
        let name = name.trimmingCharacters(in: .whitespaces)
        if let id = zones.first(where: { $0.value.contains(name) })?.key { return TimeZone(identifier: id) }
        guard name.count > 2 else { return nil }
        let place = name.replacing(" ", with: "_")
        return TimeZone.knownTimeZoneIdentifiers.first { $0.split(separator: "/").last?.lowercased() == place }.flatMap(TimeZone.init(identifier:))
    }

    /// The short names people write, and large cities without a zone of their own. PST means the clock in Los Angeles, also in summer.
    private static let zones: [String: Set<String>] = [
        "America/Los_Angeles": ["pst", "pdt", "pt", "la", "sf", "san francisco", "seattle", "california"], "America/Denver": ["mst", "mdt", "mt"], "America/Chicago": ["cst", "cdt", "ct", "texas", "dallas", "austin"],
        "America/New_York": ["est", "edt", "et", "nyc", "ny", "boston", "washington", "miami"], "America/Sao_Paulo": ["brt"], "GMT": ["gmt", "utc", "z"], "Europe/London": ["bst", "uk", "england"],
        "Europe/Paris": ["cet", "cest", "france"], "Europe/Berlin": ["germany", "munich", "frankfurt"], "Europe/Athens": ["eet", "eest"], "Europe/Moscow": ["msk"], "Asia/Dubai": ["gst", "uae"],
        "Asia/Kolkata": ["ist", "india", "delhi", "new delhi", "mumbai", "bangalore", "bengaluru", "pune", "hyderabad", "chennai", "ahmedabad"], "Asia/Singapore": ["sgt"], "Asia/Hong_Kong": ["hkt"],
        "Asia/Shanghai": ["china", "beijing", "shenzhen"], "Asia/Tokyo": ["jst", "japan"], "Asia/Seoul": ["kst", "korea"], "Australia/Sydney": ["aest", "aedt"], "Pacific/Auckland": ["nzst", "nzdt"],
    ]
}
