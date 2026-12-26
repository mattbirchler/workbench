import Foundation

/// When an automation runs: every hour, every day, on weekdays, once a
/// week or once a month, at a time of day on this Mac's clock.
public struct AutomationSchedule: Codable, Equatable, Hashable, Sendable {
    public enum Every: Codable, Equatable, Hashable, Sendable {
        case hour
        case day
        /// Monday to Friday.
        case weekday
        /// 1 is Sunday, as `Calendar` counts.
        case week(weekday: Int)
        /// 1 to 28, so every month has the day.
        case month(day: Int)
    }

    public var every: Every
    /// 0 to 23. Not used by an hourly schedule.
    public var hour: Int
    public var minute: Int

    public init(every: Every, hour: Int = 0, minute: Int = 0) {
        self.every = every
        self.hour = hour
        self.minute = minute
    }

    /// The first time it's due after `date`.
    public func next(after date: Date, calendar: Calendar = .current) -> Date? {
        func find(_ parts: DateComponents) -> Date? {
            calendar.nextDate(after: date, matching: parts, matchingPolicy: .nextTime)
        }
        switch every {
        case .hour:
            return find(DateComponents(minute: minute, second: 0))
        case .day:
            return find(DateComponents(hour: hour, minute: minute, second: 0))
        case .weekday:
            return (2...6).compactMap { find(DateComponents(hour: hour, minute: minute, second: 0, weekday: $0)) }.min()
        case .week(let weekday):
            return find(DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday))
        case .month(let day):
            return find(DateComponents(day: day, hour: hour, minute: minute, second: 0))
        }
    }

    /// "Weekdays at 7:00", "Every hour at :30", "The 1st of the month at 7:00".
    public func summary(calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch every {
        case .hour: return "Every hour at :" + String(format: "%02d", minute)
        case .day: return "Every day at \(time(calendar, locale))"
        case .weekday: return "Weekdays at \(time(calendar, locale))"
        case .week(let weekday):
            var named = calendar
            named.locale = locale
            let names = named.weekdaySymbols
            let name = names.indices.contains(weekday - 1) ? names[weekday - 1] : "week"
            return "Every \(name) at \(time(calendar, locale))"
        case .month(let day):
            return "The \(Self.ordinal(day)) of the month at \(time(calendar, locale))"
        }
    }

    private func time(_ calendar: Calendar, _ locale: Locale) -> String {
        guard let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour, minute: minute)) else {
            return String(format: "%d:%02d", hour, minute)
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    static func ordinal(_ day: Int) -> String {
        switch (day % 10, day % 100) {
        case (_, 11...13): "\(day)th"
        case (1, _): "\(day)st"
        case (2, _): "\(day)nd"
        case (3, _): "\(day)rd"
        default: "\(day)th"
        }
    }

    // MARK: Reading what was typed

    public struct Problem: Error, Equatable {
        public var message: String
    }

    /// A schedule from the words `bench schedule` takes: `every` is
    /// "hour", "day", "weekday", a day of the week, or a day of the month
    /// like "1st" or "month"; `at` is a time like "7", "7:30", "7:30pm" or
    /// "18:00", or the minute past each hour for an hourly one.
    public static func parse(every: String, at: String?) throws -> AutomationSchedule {
        let word = every.trimmingCharacters(in: .whitespaces).lowercased()
        let days = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]
        let kind: Every
        if ["hour", "hourly"].contains(word) {
            kind = .hour
        } else if ["day", "daily", "night", "nightly", "morning"].contains(word) {
            kind = .day
        } else if ["weekday", "weekdays"].contains(word) {
            kind = .weekday
        } else if ["month", "monthly"].contains(word) {
            kind = .month(day: 1)
        } else if word.count >= 3, word.allSatisfy(\.isLetter), let day = days[String(word.prefix(3))],
                  ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
                    .contains(where: { $0.hasPrefix(word) || $0 + "s" == word }) {
            kind = .week(weekday: day)
        } else if let day = Int(word.prefix { $0.isNumber }), ["", "st", "nd", "rd", "th"].contains(String(word.drop { $0.isNumber })) {
            guard (1...28).contains(day) else {
                throw Problem(message: "A monthly automation runs on a day from the 1st to the 28th, so every month has it.")
            }
            kind = .month(day: day)
        } else {
            throw Problem(message: "“\(every)” isn't a schedule. Give --every hour, day, weekday, a day like monday, or a day of the month like 1st.")
        }
        if kind == .hour {
            let text = (at ?? "0").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ":", with: "")
            guard let minute = Int(text), (0...59).contains(minute) else {
                throw Problem(message: "For an hourly automation, --at is the minute past the hour, like :30.")
            }
            return AutomationSchedule(every: .hour, minute: minute)
        }
        guard let at, !at.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw Problem(message: "Say what time with --at, like --at 7:00.")
        }
        guard let time = clock(at) else {
            throw Problem(message: "“\(at)” isn't a time. Give one like 7:00, 7:30pm or 18:00.")
        }
        return AutomationSchedule(every: kind, hour: time.hour, minute: time.minute)
    }

    /// "7", "7:30", "7am", "7:30 PM", "18:00".
    static func clock(_ text: String) -> (hour: Int, minute: Int)? {
        var word = text.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ".", with: "")
        var half: String?
        for suffix in ["am", "pm"] where word.hasSuffix(suffix) {
            half = suffix
            word.removeLast(2)
        }
        let parts = word.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), var hour = Int(parts[0]) else { return nil }
        let minute = parts.count == 2 ? Int(parts[1]) : 0
        guard let minute, (0...59).contains(minute) else { return nil }
        if let half {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (half == "pm" ? 12 : 0)
        }
        guard (0...23).contains(hour) else { return nil }
        return (hour, minute)
    }
}

/// A day on the calendar with no time or time zone, so the last day of an
/// automation on another Mac is the day that was picked, wherever that Mac
/// is. Saved as "2026-12-31".
public struct CalendarDay: Codable, Comparable, Hashable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` falls on.
    public init(_ date: Date, calendar: Calendar = .current) {
        let parts = Self.gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 2026, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// A day written as "2026-12-31", or nil when it isn't one.
    public init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        self.init(year: year, month: month, day: day)
        // February 30 would otherwise roll over into March.
        guard CalendarDay(start()) == self else { return nil }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let day = CalendarDay(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "\(text) isn't a day")
        }
        self = day
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }

    /// "2026-12-31".
    public var text: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// When the day begins.
    public func start(calendar: Calendar = .current) -> Date {
        Self.gregorian(calendar).date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
    }

    public static func < (a: CalendarDay, b: CalendarDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    /// The same clock, counting years as the text form does.
    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }
}

/// A prompt Workbench sends to an agent on a schedule.
public struct Automation: Codable, Equatable, Identifiable, Sendable {
    /// Where a run does its work.
    public enum Place: String, Codable, Sendable, CaseIterable {
        /// A new branch and worktree each time, like any agent.
        case branch
        /// A new tab in the project's own folder, for runs that only report.
        case folder

        public var name: String {
            switch self {
            case .branch: "A new branch each run"
            case .folder: "The project folder"
            }
        }
    }

    public var id: UUID
    public var name: String
    public var prompt: String
    public var projectID: UUID
    /// Which agent does the work. Nil for the one new tabs use.
    public var agent: AgentID?
    /// The model its agent starts on, as the agent's own `--model` takes
    /// it: one of its catalog's, like "opus", or a full name. Nil for
    /// whichever model the agent starts on by itself.
    public var model: String?
    /// How hard it thinks. Nil for the effort the agent has saved.
    public var effort: EffortLevel?
    public var schedule: AutomationSchedule
    public var place: Place
    /// The last day it runs. Once that day is over it's switched off, and
    /// kept, so it can be started again with a new one. Nil runs until
    /// it's paused.
    public var lastDay: CalendarDay?
    public var isPaused: Bool
    /// Why Workbench paused it by itself, like failing three times running.
    /// Nil when you paused it, or it isn't paused.
    public var pausedReason: String?
    /// Whether a time the Mac slept through still runs when it wakes. Off,
    /// a missed time is skipped.
    public var catchesUp: Bool
    /// A scheduled run is skipped while this much of the plan is used, 0
    /// to 100. Nil runs whatever the plan has left.
    public var usageLimit: Int?
    public var created: Date
    /// When its schedule was last acted on. The next run is the first
    /// time due after this, so a time missed while the Mac slept is still
    /// found, once, however many were missed.
    public var lastHandled: Date

    public init(id: UUID = UUID(), name: String, prompt: String, projectID: UUID, agent: AgentID? = nil,
                model: String? = nil, effort: EffortLevel? = nil, schedule: AutomationSchedule, place: Place = .branch, lastDay: CalendarDay? = nil, isPaused: Bool = false, catchesUp: Bool = true,
                usageLimit: Int? = Automation.standardUsageLimit, created: Date = .now) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.projectID = projectID
        self.agent = agent
        self.model = model
        self.effort = effort
        self.schedule = schedule
        self.place = place
        self.lastDay = lastDay
        self.isPaused = isPaused
        self.catchesUp = catchesUp
        self.usageLimit = usageLimit
        self.created = created
        self.lastHandled = created
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        prompt = try c.decode(String.self, forKey: .prompt)
        projectID = try c.decode(UUID.self, forKey: .projectID)
        agent = try c.decodeIfPresent(AgentID.self, forKey: .agent)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        // A level a later version adds reads as the agent's own.
        effort = (try c.decodeIfPresent(String.self, forKey: .effort)).flatMap(EffortLevel.init(rawValue:))
        schedule = try c.decode(AutomationSchedule.self, forKey: .schedule)
        place = try c.decodeIfPresent(Place.self, forKey: .place) ?? .branch
        lastDay = try c.decodeIfPresent(CalendarDay.self, forKey: .lastDay)
        isPaused = try c.decodeIfPresent(Bool.self, forKey: .isPaused) ?? false
        pausedReason = try c.decodeIfPresent(String.self, forKey: .pausedReason)
        catchesUp = try c.decodeIfPresent(Bool.self, forKey: .catchesUp) ?? true
        // No key at all is a file from before limits; a null is "no limit".
        usageLimit = c.contains(.usageLimit) ? try c.decodeIfPresent(Int.self, forKey: .usageLimit) : Automation.standardUsageLimit
        created = try c.decode(Date.self, forKey: .created)
        lastHandled = try c.decodeIfPresent(Date.self, forKey: .lastHandled) ?? created
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(projectID, forKey: .projectID)
        try c.encodeIfPresent(agent, forKey: .agent)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(effort, forKey: .effort)
        try c.encode(schedule, forKey: .schedule)
        try c.encode(place, forKey: .place)
        try c.encodeIfPresent(lastDay, forKey: .lastDay)
        try c.encode(isPaused, forKey: .isPaused)
        try c.encodeIfPresent(pausedReason, forKey: .pausedReason)
        try c.encode(catchesUp, forKey: .catchesUp)
        // Written even when nil, so "no limit" isn't read back as the usual one.
        try c.encode(usageLimit, forKey: .usageLimit)
        try c.encode(created, forKey: .created)
        try c.encode(lastHandled, forKey: .lastHandled)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, prompt, projectID, agent, model, effort, schedule, place, lastDay, isPaused, pausedReason, catchesUp, usageLimit, created, lastHandled
    }

    // MARK: Whether a due run should start

    /// How much of the plan a new automation leaves alone.
    public static let standardUsageLimit = 80
    /// A run this late or later isn't worth starting: the next one is
    /// nearer than the one it missed.
    public static let lateAllowance: TimeInterval = 6 * 3600
    /// How late a run can start and still count as on time.
    public static let onTime: TimeInterval = 300
    /// This many runs in a row that couldn't start, and it pauses itself.
    public static let failuresBeforePausing = 3

    public enum Decision: Equatable, Sendable {
        case run
        /// Not this time, and why.
        case skip(String)
    }

    /// Whether the run due at `due` should start now. `isRunning` is
    /// whether its last run is still going, and `percentUsed` how much of
    /// the plan is spent, when that's known.
    public func decide(due: Date, now: Date, isRunning: Bool, percentUsed: Double?) -> Decision {
        let late = now.timeIntervalSince(due)
        if late > Self.onTime {
            if !catchesUp { return .skip("This Mac was asleep, or Workbench was closed, at its time.") }
            if late > Self.lateAllowance {
                return .skip("It was \(PlanLimit.shortDuration(late)) past its time when this Mac woke, so it's waiting for the next one.")
            }
        }
        if isRunning { return .skip("Its last run was still going.") }
        if let usageLimit, let percentUsed, percentUsed >= Double(usageLimit) {
            return .skip("\(Int(percentUsed.rounded()))% of your plan was used, and it stops at \(usageLimit)%.")
        }
        return .run
    }

    /// When it next runs, or nil while it's paused or when its last day
    /// has no more runs in it.
    public func nextRun(calendar: Calendar = .current) -> Date? {
        guard !isPaused, let next = schedule.next(after: lastHandled, calendar: calendar) else { return nil }
        if let lastDay, CalendarDay(next, calendar: calendar) > lastDay { return nil }
        return next
    }

    /// Whether its last day is over.
    public func isPastLastDay(at now: Date = .now, calendar: Calendar = .current) -> Bool {
        lastDay.map { CalendarDay(now, calendar: calendar) > $0 } ?? false
    }

    /// Whether it's off and its last day is over, so starting it again
    /// takes a new last day, or none.
    public func hasEnded(at now: Date = .now, calendar: Calendar = .current) -> Bool {
        isPaused && isPastLastDay(at: now, calendar: calendar)
    }

    /// Pauses it, or starts it again. Coming back counts from now: what
    /// was due while it was paused stays missed. A last day that's over
    /// goes, or it would stop again at once.
    public mutating func setPaused(_ paused: Bool, now: Date = .now, calendar: Calendar = .current) {
        guard isPaused != paused else { return }
        isPaused = paused
        pausedReason = nil
        guard !paused else { return }
        lastHandled = now
        if isPastLastDay(at: now, calendar: calendar) { lastDay = nil }
    }

    /// The time it should have run by `now` and hasn't, if there is one.
    public func due(at now: Date, calendar: Calendar = .current) -> Date? {
        guard let next = nextRun(calendar: calendar), next <= now else { return nil }
        return next
    }

    /// What a run's agent is sent: the prompt, and a line saying nobody
    /// may be there to answer.
    public var runPrompt: String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines) + """


            (Workbench sent this on a schedule, as the automation “\(name)”. The user may not be at their Mac, \
            so don't stop to ask for anything you can decide yourself, and end with a short summary of what you did or found.)
            """
    }

    /// The model and effort it was given, for a line in a list: "Opus,
    /// High", "Opus", "High effort". Nil when both are the agent's own.
    /// `models` is its agent's, to put a name to the model.
    public func modelSummary(models: [ModelChoice] = []) -> String? {
        let name = model.map { alias in models.first { $0.alias == alias }?.name ?? alias }
        switch (name, effort) {
        case (let name?, let effort?): return "\(name), \(effort.name)"
        case (let name?, nil): return name
        case (nil, let effort?): return "\(effort.name) effort"
        case (nil, nil): return nil
        }
    }

    /// A name from the prompt's first words: "Update the dependencies".
    public static func suggestedName(from prompt: String) -> String {
        let line = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let words = line.split(separator: " ").prefix(5).joined(separator: " ")
        let trimmed = words.trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!? "))
        return trimmed.isEmpty ? "Automation" : String(trimmed.prefix(48))
    }

    /// The branch one run works on: "auto/update-the-dependencies-12-17".
    public func branch(for date: Date, calendar: Calendar = .current) -> String {
        let slug = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let tidy = String(slug).split(separator: "-").joined(separator: "-")
        let parts = calendar.dateComponents([.month, .day], from: date)
        return "auto/\(tidy.isEmpty ? "run" : String(tidy.prefix(32)))-\(String(format: "%02d-%02d", parts.month ?? 0, parts.day ?? 0))"
    }
}

/// One time an automation ran, or didn't.
public struct AutomationRun: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable {
        /// Its agent is working, or waiting on you.
        case running
        case finished
        /// It couldn't start.
        case failed
        /// It was due and Workbench chose not to start it.
        case skipped
    }

    public var id: UUID
    public var automationID: UUID
    /// When it was meant to run. A run asked for by hand has the time it
    /// was asked.
    public var due: Date
    public var started: Date
    public var state: State
    /// The agent's worktree, or the project for a run in its folder.
    public var projectID: UUID?
    public var tabID: UUID?
    public var branch: String?
    /// What it said when it stopped, or why it failed or was skipped.
    public var note: String?
    public var ended: Date?
    /// Its agent is asking you something.
    public var needsYou: Bool

    public init(id: UUID = UUID(), automationID: UUID, due: Date, started: Date, state: State = .running,
                projectID: UUID? = nil, tabID: UUID? = nil, branch: String? = nil, note: String? = nil, ended: Date? = nil) {
        self.id = id
        self.automationID = automationID
        self.due = due
        self.started = started
        self.state = state
        self.projectID = projectID
        self.tabID = tabID
        self.branch = branch
        self.note = note
        self.ended = ended
        self.needsYou = false
    }

    /// How long after its time it started, when that's worth mentioning:
    /// a minute or two is only the timer.
    public var lateBy: TimeInterval? {
        let late = started.timeIntervalSince(due)
        return late >= 300 ? late : nil
    }
}

/// A Mac's automations as another device sees them: each one, and the
/// latest runs of each, newest first.
public struct AutomationList: Codable, Equatable, Sendable {
    public var automations: [Automation]
    public var runs: [AutomationRun]

    /// How many runs of each automation go to other devices.
    public static let runsEach = 10

    public init(automations: [Automation], runs: [AutomationRun]) {
        self.automations = automations
        self.runs = runs
    }

    /// The list with only the latest few runs of each automation, so it
    /// stays small however long the history is.
    public static func trimmed(automations: [Automation], runs: [AutomationRun]) -> AutomationList {
        var kept: [UUID: Int] = [:]
        let latest = runs.filter { run in
            kept[run.automationID, default: 0] += 1
            return kept[run.automationID, default: 0] <= runsEach
        }
        return AutomationList(automations: automations, runs: latest)
    }

    public func runs(of id: UUID) -> [AutomationRun] { runs.filter { $0.automationID == id } }
}

/// How automations are put into words, the same on every device.
public enum AutomationWording {
    /// "today at 7:00 AM", "Monday at 3:00 AM", "Jan 4 at 7:00 AM".
    public static func when(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return "today at \(time)" }
        if let next = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: next) { return "tomorrow at \(time)" }
        if let last = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: last) { return "yesterday at \(time)" }
        if abs(date.timeIntervalSince(now)) < 6 * 86400 { return "\(date.formatted(.dateTime.weekday(.wide))) at \(time)" }
        return "\(date.formatted(.dateTime.month(.abbreviated).day())) at \(time)"
    }

    /// How a run went, in a line.
    public static func outcome(of run: AutomationRun) -> String {
        let late = run.lateBy.map { "Ran \(PlanLimit.shortDuration($0)) late. " } ?? ""
        let note = run.note?.split(whereSeparator: \.isNewline).first.map(String.init)
        switch run.state {
        case .running: return late + (run.needsYou ? "Needs you" : "Running now")
        case .finished: return late + (note ?? "Finished")
        case .failed: return "Didn't start. " + (note ?? "")
        case .skipped: return "Skipped. " + (note ?? "")
        }
    }

    /// When it runs next, or why it won't: the small line under a row.
    public static func next(for automation: Automation, hasRun: Bool, now: Date = .now) -> String {
        if let reason = automation.pausedReason { return reason + " Turn it back on once it's fixed." }
        let ends = automation.lastDay.map { day($0, now: now) }
        if automation.isPaused {
            if let ends, automation.hasEnded(at: now) { return "Ended \(ends)" }
            return "Paused"
        }
        guard let date = automation.nextRun() else { return ends.map { "No more runs. Ends after \($0)" } ?? "" }
        // Due already: the next look at the clock starts it.
        if date <= now { return "Starting soon" }
        return (hasRun ? "Next run " : "First run ") + when(date, now: now) + (ends.map { ". Ends after \($0)" } ?? "")
    }

    /// "today", "Jan 17", or "Jan 17, 2028" when it's most of a year away.
    public static func day(_ day: CalendarDay, now: Date = .now, calendar: Calendar = .current) -> String {
        if day == CalendarDay(now, calendar: calendar) { return "today" }
        let date = day.start(calendar: calendar)
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return date.formatted(abs(date.timeIntervalSince(now)) < 300 * 86400 ? style : style.year())
    }
}
