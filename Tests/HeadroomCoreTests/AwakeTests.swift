import CSchedule
import Foundation
import Testing
@testable import HeadroomCore

struct AwakeTests {
    /// Saturday 26 December 2026, 19:30 UTC.
    private let now = Date(timeIntervalSince1970: 1_798_313_400)
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func request(_ text: String) -> AwakeRequest? { AwakeRequest(text, now: now, calendar: calendar) }

    @Test(arguments: [("2h", 7200.0), ("90m", 5400), ("1h30m", 5400), ("1.5 hours", 5400), ("awake for 10 min", 600), ("45s", 45), ("1 h 5 m", 3900)])
    func readsDurations(text: String, seconds: Double) { #expect(request(text) == .until(now + seconds)) }

    @Test func readsTimes() {
        #expect(request("until 9pm") == .until(now + 5400))
        #expect(request("21:00") == .until(now + 5400))
        #expect(request("until 9:15 pm") == .until(now + 6300))
        // Already over today.
        #expect(request("5pm") == .until(now + 21.5 * 3600))
        #expect(request("12am") == .until(now + 4.5 * 3600))
    }

    @Test(arguments: ["", "slack", "0m", "25:00", "13pm", "5", "until", "while", "mon", "mon 9", "mon 9-9", "xyz 9-10", "9-10", "999999999h", "mon-xyz 9-10"])
    func refusesTheRest(text: String) { #expect(request(text) == nil) }

    @Test func readsAppsAndSchedules() {
        #expect(request("while Visual Studio") == .whileRunning("visual studio"))
        for (text, label) in [
            ("mon-fri 9-17", "Weekdays 09:00 to 17:00"), ("Monday and Thursday from 09:00 to 14:00", "Mon, Thu 09:00 to 14:00"),
            ("every day 10pm-2am", "Every day 22:00 to 02:00"), ("sat, sun 8:30 - 12", "Weekends 08:30 to 12:00"), ("fri-mon 1-2", "Mon, Fri, Sat, Sun 01:00 to 02:00"),
        ] {
            guard case .weekly(let schedule) = request(text) else { Issue.record("\(text)"); continue }
            #expect(schedule.label == label)
            #expect(AwakeSchedule(saved: schedule.saved) == schedule)
        }
    }

    @Test func knowsWhenASchedulesRuns() throws {
        // Saturday 22:00 to 02:00 runs into Sunday.
        let night = HRSchedule(days: 1 << 6, from: 1320, to: 120, paused: false)
        #expect(hr_schedule_covers(night, 6, 1320) && hr_schedule_covers(night, 0, 119))
        #expect(!hr_schedule_covers(night, 0, 120) && !hr_schedule_covers(night, 6, 119) && !hr_schedule_covers(night, 0, 1320))
        #expect(hr_schedule_next_change([night], 1, 6, 1170) == 150)
        #expect(hr_schedule_next_change([night], 1, 6, 1330) == 230)
        #expect(hr_schedule_next_change([night], 1, 0, 120) == 6 * 1440 + 1200)
        var paused = night
        paused.paused = true
        #expect(!hr_schedule_covers(paused, 6, 1320) && hr_schedule_next_change([paused], 1, 6, 0) == -1)
        #expect(hr_schedule_next_change([], 0, 0, 0) == -1)
        let schedule = try #require(AwakeSchedule(saved: "64 1140 1200 0"))
        #expect(schedule.covers(now, calendar: calendar))
        for broken in ["", "1 2", "0 1 2 0", "128 1 2 0", "1 1440 2 0", "1 -1 2 0"] { #expect(AwakeSchedule(saved: broken) == nil) }
    }
}
