import AppKit
import HeadroomCore
import IOKit.pwr_mgt

/// Keeps the Mac awake for a time, while an app runs, or every week. The menu bar part does the work and follows these settings.
@MainActor
final class AwakeModel: EntryModel {
    private static let session = "awake", schedules = "awakeSchedules"
    private var asked: String?

    override var prompt: String { "Try 2h, until 5pm, while Slack or mon-fri 9-17" }
    override var emptyHint: String { "Try 45m, 2h, 5:30pm, while Slack or mon-fri 9:00-17:00" }

    override func prepare() { asked = nil }
    override func reload() { arrange() }

    private static var defaults: UserDefaults { .standard }
    private static var saved: [AwakeSchedule] {
        get { (defaults.stringArray(forKey: schedules) ?? []).compactMap(AwakeSchedule.init(saved:)) }
        set { defaults.set(newValue.map(\.saved), forKey: schedules) }
    }

    /// Nil when the Mac sleeps as usual.
    static var status: String? {
        if let session = defaults.dictionary(forKey: session) {
            if let name = session["name"] as? String { return "On while \(name) runs" }
            if session["lid"] as? String == "stop" { return "On until you close the laptop" }
            if session["lid"] as? String == "run" { return "On, even with the laptop closed" }
            guard let until = session["until"] as? Double, until > 0 else { return "On until you turn it off" }
            if until > Date().timeIntervalSince1970 { return "On until \(time(Date(timeIntervalSince1970: until)))" }
        }
        return saved.contains { $0.covers(Date()) } ? "On by schedule" : nil
    }

    private static func time(_ date: Date) -> String {
        let clock = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? clock : "\(date.formatted(.dateTime.weekday(.wide))), \(clock)"
    }

    private static func start(until: Date? = nil, app: NSRunningApplication? = nil, lid: String? = nil) {
        var session: [String: Any] = ["until": until?.timeIntervalSince1970 ?? 0]
        if let app, let id = app.bundleIdentifier { (session["app"], session["name"]) = (id, app.localizedName ?? id) }
        if let lid { session["lid"] = lid }
        defaults.set(session, forKey: Self.session)
    }

    /// Also pauses a schedule that runs now, or the Mac would stay awake.
    private static func stop() {
        defaults.removeObject(forKey: session)
        saved = saved.map { schedule in
            var schedule = schedule
            if schedule.covers(Date()) { schedule.paused = true }
            return schedule
        }
    }

    /// The button in the panel. Stays on until the user turns it off, or turns off whatever is on.
    static func toggle() {
        if status == nil { start() } else { stop() }
    }

    /// Nil when no app with that name runs.
    static func entry(for request: AwakeRequest, done: @escaping @MainActor () -> Void) -> Entry? {
        switch request {
        case .until(let date):
            return Entry(id: "asked", title: "Stay awake until \(time(date))", icon: .symbol("cup.and.saucer.fill"), verb: "Start") { start(until: date); done() }
        case .weekly(let schedule):
            return Entry(id: "asked", title: schedule.label, detail: "Every week", icon: .symbol("calendar"), verb: "Add") {
                if !saved.contains(where: { ($0.days, $0.from, $0.to) == (schedule.days, schedule.from, schedule.to) }) { saved.append(schedule) }
                done()
            }
        case .whileRunning(let name):
            let fits = running.compactMap { app in Match.rank(name, in: app.localizedName ?? "").map { (rank: $0, app: app) } }
            return fits.min { $0.rank < $1.rank }.map { entry(for: $0.app, done: done) }
        }
    }

    private static func entry(for app: NSRunningApplication, done: @escaping @MainActor () -> Void) -> Entry {
        Entry(id: "app \(app.processIdentifier)", section: "While an app runs", title: "While \(app.localizedName ?? "it") runs", icon: .app(app.bundleURL?.path ?? ""), verb: "Start") {
            start(app: app)
            done()
        }
    }

    private static var running: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
    }

    override func entries(for search: String) -> [Entry] {
        let close: @MainActor () -> Void = { [weak self] in self?.done?(.hide) }
        if let request = AwakeRequest(search), let entry = Self.entry(for: request, done: close) { return [entry] }

        var all: [Entry] = []
        if let status = Self.status {
            all.append(Entry(id: "stop", title: "Turn off", detail: status, icon: .symbol("moon.zzz"), verb: "Turn off") { Self.stop(); close() })
        }
        all.append(Entry(id: "on", section: "Stay awake", title: "Until I turn it off", icon: .symbol("cup.and.saucer.fill"), verb: "Start") { Self.start(); close() })
        all.append(Entry(id: "lid", section: "Stay awake", title: "Until I close the laptop", icon: .symbol("laptopcomputer"), verb: "Start") { Self.start(lid: "stop"); close() })
        all.append(Entry(id: "always", section: "Stay awake", title: "Even with the laptop closed", detail: "Until you turn it off or 10% battery", icon: .symbol("bolt.fill"), verb: "Start") {
            Self.start(lid: "run")
            close()
        })
        for (label, minutes) in [("10 minutes", 10), ("30 minutes", 30), ("1 hour", 60), ("2 hours", 120), ("4 hours", 240), ("8 hours", 480), ("12 hours", 720)] {
            all.append(Entry(id: label, section: "Stay awake", title: "For \(label)", icon: .symbol("clock"), verb: "Start") {
                Self.start(until: Date(timeIntervalSinceNow: Double(minutes) * 60))
                close()
            })
        }
        all += Self.running.map { Self.entry(for: $0, done: close) }
        for schedule in Self.saved {
            all.append(Entry(
                id: "schedule \(schedule.days) \(schedule.from) \(schedule.to)", section: "Every week", title: schedule.label, detail: schedule.paused ? "Paused" : nil, icon: .symbol("calendar"),
                verb: schedule.paused ? "Resume" : "Pause", removeVerb: "Delete",
                remove: { [weak self] in Self.saved.removeAll { $0 == schedule }; self?.arrange() }
            ) { [weak self] in
                Self.saved = Self.saved.map { one in
                    var one = one
                    if one == schedule { one.paused.toggle() }
                    return one
                }
                self?.arrange()
            })
        }
        all += options + blockers
        guard !search.isEmpty else { return all }
        return all.filter { Match.rank(search, in: $0.title) != nil || Match.rank(search, in: $0.section ?? "") != nil }
    }

    // MARK: Options

    private var options: [Entry] {
        let limit = Self.defaults.integer(forKey: "awakeBattery")
        return [
            toggle("awakeDisplay", "Keep the display on too", standard: true),
            toggle("awakeLid", "Keep running with the laptop closed"),
            Entry(id: "awakeBattery", section: "Options", title: "Stop when the battery is low", detail: limit > 0 ? "Below \(limit)%" : "Off", icon: .symbol("battery.25percent"), verb: "Change") { [weak self] in
                let steps = [0, 10, 20, 30, 50]
                Self.defaults.set(steps[((steps.firstIndex(of: limit) ?? 0) + 1) % steps.count], forKey: "awakeBattery")
                self?.arrange()
            },
            toggle("awakeAtStart", "Start when Headroom opens"),
            toggle("awakeOnPower", "Start when the power adapter is connected"),
        ]
    }

    private func toggle(_ key: String, _ title: String, standard: Bool = false) -> Entry {
        let on = Self.defaults.object(forKey: key) as? Bool ?? standard
        return Entry(id: key, section: "Options", title: title, detail: on ? "On" : "Off", icon: .symbol(on ? "checkmark.square" : "square"), verb: on ? "Turn off" : "Turn on") { [weak self] in
            Self.defaults.set(!on, forKey: key)
            self?.arrange()
        }
    }

    // MARK: What keeps the Mac awake

    /// Everything that holds off sleep now, with a way to stop it. The first ⌘⌫ asks, the second one does it.
    private var blockers: [Entry] {
        var list: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&list) == kIOReturnSuccess, let all = list?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        let types = ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep", "PreventSystemSleep", "NoDisplaySleepAssertion", "NoIdleSleepAssertion"]
        var found: [Entry] = []
        for pid in all.keys.map(\.int32Value).sorted() {
            let first = all[NSNumber(value: pid)]?.first { one in
                types.contains(one["AssertType"] as? String ?? "") && one["AssertLevel"] as? Int != 0
            }
            guard let first else { continue }
            let app = NSRunningApplication(processIdentifier: pid)
            let name = app?.localizedName ?? first["Process Name"] as? String ?? "Process \(pid)"
            // The work of macOS itself, like playing sound, is not the user's to stop.
            var info = proc_bsdinfo()
            let own = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 && info.pbi_uid == getuid() && name != "Headroom"
            var reason = first["AssertName"] as? String ?? ""
            if name == "caffeinate" {
                var parent = [CChar](repeating: 0, count: 256)
                let length = proc_name(Int32(info.pbi_ppid), &parent, 256)
                reason = length > 0 ? "Started by \(String(decoding: parent.prefix(Int(length)).map(UInt8.init(bitPattern:)), as: UTF8.self))" : "Command line tool"
            }
            let asks = asked == "blocker \(pid)"
            var entry = Entry(
                id: "blocker \(pid)", section: "What keeps your Mac awake now", title: name, detail: asks ? "Press ⌘⌫ again to quit it" : reason,
                icon: app?.bundleURL.map { Entry.Icon.app($0.path) } ?? .symbol("terminal"), verb: "Open Activity Monitor"
            ) { [weak self] in
                NSWorkspace.shared.open(URL(filePath: "/System/Applications/Utilities/Activity Monitor.app"))
                self?.done?(.hide)
            }
            if own {
                entry.removeVerb = "Quit \(name)"
                entry.remove = { [weak self] in self?.quit(pid, app) }
            }
            found.append(entry)
        }
        return found
    }

    private func quit(_ pid: pid_t, _ app: NSRunningApplication?) {
        let id = "blocker \(pid)"
        guard asked == id else {
            asked = id
            return arrange()
        }
        asked = nil
        // An app can ask to save first. Nothing is forced.
        if app?.activationPolicy == .regular { app?.terminate() } else { kill(pid, SIGTERM) }
        arrange()
    }
}
