import BenchKit
import SwiftUI

/// One project's row in the day, with the Mac it's on.
struct OverviewDayRow: Identifiable {
    let mac: String
    let row: CompanionDay.Row
    var id: String { "\(mac)/\(row.id)" }
    var name: String { row.name }
    var day: ProjectDay { row.day }
    var isClosed: Bool { row.isClosed == true }
}

/// The day your agents have had, across every Mac that has sent one.
struct OverviewDayData {
    let daysBack: Int
    let rows: [OverviewDayRow]
    let start: Date
    let readAt: Date
    /// What the day's work would cost at API prices, when a Mac knows.
    let cost: Double?
    let projectCount: Int

    /// Nil when no Mac has anything in the day.
    init?(days: [(mac: String, day: CompanionDay)], daysBack: Int) {
        let rows = days.flatMap { entry in entry.day.rows.map { OverviewDayRow(mac: entry.mac, row: $0) } }
        guard !rows.isEmpty, let first = days.first?.day else { return nil }
        self.daysBack = daysBack
        self.rows = rows
        start = days.map(\.day.start).min() ?? first.start
        readAt = days.map(\.day.readAt).max() ?? first.readAt
        let costs = days.compactMap(\.day.cost)
        cost = costs.isEmpty ? nil : costs.reduce(0, +)
        projectCount = days.reduce(0) { $0 + ($1.day.projectCount ?? $1.day.rows.count) }
    }

    var isToday: Bool { daysBack == 0 }
    var workingTime: TimeInterval { rows.reduce(0) { $0 + $1.day.workingTime } }
    var waitingTime: TimeInterval { rows.reduce(0) { $0 + $1.day.waitingTime } }
    var promptCount: Int { rows.reduce(0) { $0 + $1.day.prompts.count } }
    var linesAdded: Int { rows.reduce(0) { $0 + $1.day.linesAdded } }
    var linesRemoved: Int { rows.reduce(0) { $0 + $1.day.linesRemoved } }

    /// The hours the timeline covers.
    var hours: (start: Date, end: Date) {
        DayText.hours(spans: rows.flatMap { $0.day.work + $0.day.waits }, dayStart: start, readAt: readAt, isToday: isToday)
    }
}

/// A section's name, the way the Mac writes them: small, semibold, in
/// sentence case.
struct OverviewHeading: View {
    let title: String
    var count: Int?
    @Environment(\.companionPalette) private var palette

    init(_ title: String, count: Int? = nil) {
        self.title = title
        self.count = count
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).fontWeight(.semibold).foregroundStyle(palette.inkMuted)
            if let count {
                Text(verbatim: "\(count)").monospacedDigit().foregroundStyle(palette.inkMuted.opacity(0.7))
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// The card behind each part of the Overview.
    func overviewPanel(radius: CGFloat = 14) -> some View { modifier(OverviewPanel(radius: radius)) }
}

private struct OverviewPanel: ViewModifier {
    let radius: CGFloat
    @Environment(\.companionPalette) private var palette

    func body(content: Content) -> some View {
        content.plate(over: palette.surface, ink: palette.ink, hairline: palette.hairline,
                      in: RoundedRectangle(cornerRadius: radius, style: .continuous), level: .card)
    }
}

// MARK: - Timeline

/// A row per project across the hours of the day: when its agents worked,
/// when they waited on you, and when they finished. Tapping a row opens
/// its project.
struct OverviewTimeline: View {
    let data: OverviewDayData
    let open: (OverviewDayRow) -> Void
    @Environment(\.companionPalette) private var palette
    /// Closed agents share a row until you open it up.
    @State private var showsClosed = false

    var body: some View {
        let range = data.hours
        let length = max(1, range.end.timeIntervalSince(range.start))
        VStack(alignment: .leading, spacing: 12) {
            axis(range: range, length: length)
            ForEach(data.rows.filter { !$0.isClosed }) { laneRow($0, range: range, length: length) }
            let closed = data.rows.filter(\.isClosed)
            if closed.count == 1 {
                laneRow(closed[0], range: range, length: length)
            } else if !closed.isEmpty {
                closedRow(closed, range: range, length: length)
                if showsClosed {
                    ForEach(closed) { laneRow($0, range: range, length: length) }
                }
            }
            legend
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overviewPanel()
    }

    private func axis(range: (start: Date, end: Date), length: TimeInterval) -> some View {
        let hours = Int((length / 3600).rounded())
        let step = hours > 12 ? 4 : hours > 7 ? 3 : 2
        let ticks = stride(from: 0, to: hours, by: step).map { range.start.addingTimeInterval(Double($0) * 3600) }
        return GeometryReader { geo in
            ForEach(ticks, id: \.self) { tick in
                Text(tick.formatted(.dateTime.hour()))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
                    .fixedSize()
                    .offset(x: geo.size.width * tick.timeIntervalSince(range.start) / length)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func laneRow(_ row: OverviewDayRow, range: (start: Date, end: Date), length: TimeInterval) -> some View {
        let label = VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(row.isClosed ? palette.inkMuted : palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(DayText.duration(row.day.workingTime))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }
            lane(row.day, range: range, length: length)
        }
        let spoken = "\(row.name)\(row.isClosed ? ", closed" : ""): \(DayText.duration(row.day.workingTime)) working, \(DayText.duration(row.day.waitingTime)) waiting on you"
        if row.isClosed {
            // Nothing left to open.
            label
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
        } else {
            Button { open(row) } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityHint("Opens the project")
        }
    }

    private func closedRow(_ closed: [OverviewDayRow], range: (start: Date, end: Date), length: TimeInterval) -> some View {
        let working = DayText.duration(closed.reduce(0) { $0 + $1.day.workingTime })
        return Button { withAnimation(.snappy) { showsClosed.toggle() } } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(closed.count) closed agents")
                        .font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(showsClosed ? 90 : 0))
                    Spacer(minLength: 8)
                    Text(working)
                        .font(.footnote.monospacedDigit())
                }
                .foregroundStyle(palette.inkMuted)
                // Opened up, each is drawn in its own row below.
                if !showsClosed { lane(.combined(closed.map(\.day)), range: range, length: length) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(closed.count) closed agents: \(working) working")
        .accessibilityValue(showsClosed ? "Expanded" : "Collapsed")
        .accessibilityHint(showsClosed ? "Shows them as one row" : "Shows each one")
        .accessibilityAddTraits(.isButton)
    }

    private func lane(_ project: ProjectDay, range: (start: Date, end: Date), length: TimeInterval) -> some View {
        GeometryReader { geo in
            let width = geo.size.width
            let x = { (date: Date) in width * min(1, max(0, date.timeIntervalSince(range.start) / length)) }
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.ink.opacity(0.06))
                ForEach(project.work, id: \.self) { span in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(palette.working)
                        .frame(width: max(3, x(span.end) - x(span.start)), height: 16)
                        .offset(x: x(span.start))
                }
                ForEach(project.waits, id: \.self) { span in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(palette.waiting)
                        .frame(width: max(3, x(span.end) - x(span.start)), height: 16)
                        .offset(x: x(span.start))
                }
                ForEach(project.stops, id: \.self) { finish in
                    Circle()
                        .fill(palette.done)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(palette.surface, lineWidth: 1.5))
                        .offset(x: x(finish.at) - 4.5)
                }
                if data.isToday {
                    Rectangle()
                        .fill(palette.ink.opacity(0.85))
                        .frame(width: 2, height: 28)
                        .offset(x: x(data.readAt) - 1)
                }
            }
        }
        .frame(height: 22)
    }

    private var legend: some View {
        let longest = data.rows.flatMap { row in row.day.waits.map { (row.name, $0) } }.max { $0.1.duration < $1.1.duration }
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { legendItems }
                VStack(alignment: .leading, spacing: 4) { legendItems }
            }
            if let longest, longest.1.duration >= 5 * 60 {
                Text("Longest wait: \(longest.0), \(DayText.duration(longest.1.duration)) from \(longest.1.start.formatted(date: .omitted, time: .shortened))")
            }
        }
        .font(.caption)
        .foregroundStyle(palette.inkMuted)
    }

    @ViewBuilder private var legendItems: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(palette.working).frame(width: 14, height: 8)
            Text("Working")
        }
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(palette.waiting).frame(width: 14, height: 8)
            Text("Waiting on you")
        }
        HStack(spacing: 5) {
            Circle().fill(palette.done).frame(width: 9, height: 9)
            Text("Finished")
        }
        if data.isToday {
            HStack(spacing: 5) {
                Rectangle().fill(palette.ink.opacity(0.85)).frame(width: 2, height: 12)
                Text("Now")
            }
        }
    }
}

// MARK: - Totals

/// The day in four figures: work time, prompts, lines, and time spent
/// waiting on you.
struct OverviewTiles: View {
    let data: OverviewDayData
    @Environment(\.companionPalette) private var palette

    var body: some View {
        let waiting = data.waitingTime
        let prompts = data.promptCount
        let projects = data.projectCount
        let work = tile(projects == 1 ? "of agent work in 1 project" : "of agent work across \(projects) projects") {
            Text(DayText.duration(data.workingTime))
        }
        let asked = tile(prompts == 1 ? "prompt from you" : "prompts from you") {
            Text(prompts.formatted())
        }
        let lines = tile("lines written and removed by agents") {
            HStack(spacing: 6) {
                Text("+\(data.linesAdded.formatted())").foregroundStyle(DK.added)
                Text("−\(data.linesRemoved.formatted())").foregroundStyle(DK.error)
            }
        }
        // A long wait shows in the figure's color alone, as on the Mac.
        let waited = tile("agents spent waiting on you", tint: waiting >= 60 ? palette.waitingInk : nil) {
            Text(DayText.duration(waiting))
        }
        // Four across where there's room, or two rows of two.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 10) {
                Group { work; asked; lines; waited }.frame(minWidth: 160)
            }
            Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow { work; asked }
                GridRow { lines; waited }
            }
        }
    }

    private func tile(_ caption: String, tint: Color? = nil, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            value()
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint ?? palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption)
                .font(.footnote)
                .foregroundStyle(palette.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
        .overviewPanel()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Feed

/// The day's news, newest first: who's working, who needs you, who
/// waited, and who finished.
struct OverviewFeed: View {
    let data: OverviewDayData
    /// Opens the project a line is about. The flag is true for one that
    /// needs you now.
    let open: (OverviewDayRow, Bool) -> Void
    /// Whether a row's project can still be opened.
    let canOpen: (OverviewDayRow) -> Bool
    @Environment(\.companionPalette) private var palette

    private struct Event: Identifiable {
        enum Kind { case working, needsYou, waited, finished }
        var id: String
        var at: Date
        var row: OverviewDayRow
        var kind: Kind
        var text: String?
        var length: TimeInterval = 0
    }

    private var events: [Event] {
        var events: [Event] = []
        for row in data.rows {
            let day = row.day
            if data.isToday, row.row.isWorking, let span = day.work.last {
                events.append(Event(id: "s\(row.id)\(span.start.timeIntervalSince1970)", at: span.start, row: row, kind: .working, text: span.text))
            }
            for wait in day.waits {
                let stillWaiting = data.isToday && row.row.isWaiting && data.readAt.timeIntervalSince(wait.end) < 2
                events.append(Event(id: "w\(row.id)\(wait.start.timeIntervalSince1970)", at: wait.start, row: row,
                                    kind: stillWaiting ? .needsYou : .waited, text: wait.text, length: wait.duration))
            }
            // Claude Code's own note for a background report isn't news.
            for finish in day.finishes where finish.summary != "No response requested." {
                events.append(Event(id: "f\(row.id)\(finish.at.timeIntervalSince1970)", at: finish.at, row: row, kind: .finished,
                                    text: finish.summary ?? finish.prompt))
            }
        }
        return events.sorted { $0.at > $1.at }
    }

    var body: some View {
        let shown = Array(events.prefix(8))
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                OverviewHeading("Latest")
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, event in
                        if index > 0 { Divider().overlay(palette.hairline) }
                        eventRow(event)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 2)
                .overviewPanel()
            }
        }
    }

    private func eventRow(_ event: Event) -> some View {
        let (color, verb): (Color, String) = switch event.kind {
        case .working: (palette.working, "is working.")
        case .needsYou: (palette.waiting, "needs you.")
        case .waited: (palette.waiting, "waited \(DayText.duration(event.length)) for you.")
        case .finished: (palette.done, "finished.")
        }
        let opens = canOpen(event.row)
        return Button { open(event.row, event.kind == .needsYou) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(color).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    (Text("\(event.row.name) \(verb)").fontWeight(.semibold).foregroundStyle(palette.ink)
                        + Text(event.text.map { " \($0)" } ?? "").foregroundStyle(palette.inkMuted))
                        .font(.subheadline)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    Text(event.at.formatted(date: .omitted, time: .shortened))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer(minLength: 0)
                if event.kind == .needsYou, opens {
                    // An action, so the accent. The amber dot already says
                    // it's waiting.
                    Text("Answer")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Nothing to open. Not disabled, which would fade the news itself.
        .allowsHitTesting(opens)
        .accessibilityRemoveTraits(opens ? [] : .isButton)
        .accessibilityHint(opens ? "Opens the project" : "")
    }
}

// MARK: - Where the day went

/// Which projects took the most agent time, and what the day would cost.
struct OverviewShares: View {
    let data: OverviewDayData
    @Environment(\.companionPalette) private var palette

    var body: some View {
        let sorted = data.rows.filter { $0.day.workingTime >= 30 }.sorted { $0.day.workingTime > $1.day.workingTime }
        let top = Array(sorted.prefix(5))
        let rest = sorted.dropFirst(5)
        let most = max(top.first?.day.workingTime ?? 1, 1)
        if !top.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                OverviewHeading("Where the day went")
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(top) { row in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(row.name)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(DayText.duration(row.day.workingTime))
                                    .font(.footnote.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(palette.ink.opacity(0.08))
                                    Capsule().fill(palette.working)
                                        .frame(width: max(4, geo.size.width * row.day.workingTime / most))
                                }
                            }
                            .frame(height: 6)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let note = footnote(rest: rest.map(\.day)) {
                        Divider().overlay(palette.hairline)
                        Text(note)
                            .font(.footnote)
                            .foregroundStyle(palette.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overviewPanel()
            }
        }
    }

    private func footnote(rest: [ProjectDay]) -> String? {
        var parts: [String] = []
        if !rest.isEmpty {
            let time = DayText.duration(rest.reduce(0) { $0 + $1.workingTime })
            parts.append(rest.count == 1 ? "1 more adds \(time)." : "\(rest.count) more add \(time).")
        }
        if let cost = data.cost, cost >= 0.01 {
            let dollars = cost.formatted(.currency(code: "USD").precision(.fractionLength(cost < 10 ? 2 : 0)))
            parts.append(data.isToday ? "Today's work would cost about \(dollars) at API prices."
                                      : "That day's work would cost about \(dollars) at API prices.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

// MARK: - How this is counted

/// What the day's numbers count.
struct DayExplanationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionPalette) private var palette

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(DayText.explanation, id: \.title) { topic($0.title, $0.text) }
                    topic("Right now", "The cards under Right now are only the sessions open now. Closing a tab or an agent takes its card away, but its work stays in the day.")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(palette.canvas)
            .navigationTitle("How This Is Counted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func topic(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.ink)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(palette.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
