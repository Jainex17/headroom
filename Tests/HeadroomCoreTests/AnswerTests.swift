import Foundation
import Testing
@testable import HeadroomCore

@Suite struct AnswerTests {
    let us = Locale(identifier: "en_US")
    let india = TimeZone(identifier: "Asia/Kolkata")!
    /// 29 December 2026, noon in India.
    let now = Date(timeIntervalSince1970: 1_798_525_800)

    func answer(_ text: String) -> String? { Answer(text, now: now, locale: us, timeZone: india)?.text }

    @Test(arguments: [
        ("20% off 150", "120"), ("20% of 150", "30"), ("18% on 200", "236"), ("150 + 20%", "180"), ("150 - 10%", "135"), ("0.1+0.2", "0.3"), ("2+3*4", "14"), ("(2+3)*4", "20"),
        ("2^10", "1,024"), ("2^3^2", "512"), ("-2^2", "-4"), ("10/4", "2.5"), ("1,200 * 3", "3,600"), ("1,20,000 / 2", "60,000"), ("3x4", "12"), ("7 ÷ 2 =", "3.5"), ("5*-2", "-10"), ("50%*80", "40"), ("20% off 1,499.50", "1,199.6"),
    ]) func sums(_ question: String, _ expected: String) { #expect(answer(question) == expected) }

    @Test(arguments: [
        ("72 f to c", "22.22222 °C"), ("5 km in miles", "3.106856 mi"), ("5 in to cm", "12.7 cm"), ("10kg in lb", "22.04623 lb"), ("2 gb in mb", "2,000 MB"), ("1 gib to mib", "1,024 MiB"),
        ("90 min to hours", "1.5 hours"), ("2 weeks in days", "14 days"), ("100 kmh in mph", "62.13712 mph"), ("-40 c to f", "-40 °F"), ("8 fl oz to ml", "236.5882 ml"), ("10 st in kg", "63.50293 kg"), ("0 k to c", "-273.15 °C"), ("1 cup in tbsp", "16 tbsp"), ("1 gb in gib", "0.9313226 GiB"), ("1000 square feet in sqm", "92.90304 m²"),
    ]) func units(_ question: String, _ expected: String) { #expect(answer(question) == expected) }

    @Test(arguments: [
        ("3pm pst in ist", "4:30 AM, next day"), ("9:30 am ist in new york", "11:00 PM, day before"), ("15:00 in london", "9:30 AM"), ("time in tokyo", "3:30 PM"), ("now in utc", "6:30 AM"), ("12am ist to ist", "12:00 AM"), ("12pm ist in ist", "12:00 PM"),
    ]) func times(_ question: String, _ expected: String) { #expect(answer(question) == expected) }

    /// A search for an app or a snippet must not turn into an answer.
    @Test(arguments: [
        "42", "7-zip", "1password", "#gf", "awake 2h", "c++", "-", "3 in", "5 km in kg", "5 to 6", "10/0", "(2+3", "2+", "1,5+1", "25-12-2026", "080-1234-5678", "13pm in london", "25:00 in london", "3pm in nowhere", "log in", "time in",
        "photo to pdf", "2^2^2^2^2^2^2", "99999999999999999*99",
    ]) func noAnswer(_ search: String) { #expect(answer(search) == nil) }

    @Test func copiesWithoutGrouping() {
        #expect(Answer("1,200 * 3", locale: us)?.copy == "3600")
        #expect(Answer("5000 m to km", locale: us)?.copy == "5")
        #expect(Answer("1.5*3", locale: Locale(identifier: "de_DE"))?.copy == "4.5")
    }

    @Test func deepBracketsDoNotCrash() {
        #expect(answer(String(repeating: "(", count: 190) + "1") == nil)
        #expect(answer(String(repeating: "2^", count: 90) + "1") == nil)
    }
}
