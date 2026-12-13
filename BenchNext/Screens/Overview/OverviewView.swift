import BenchKit
import SwiftUI

/// One agent session shown in the Overview.
struct OverviewItem: Identifiable {
    let ref: SessionRef
    /// "Claude 2" when a project has more than one session.
    let label: String?

    var id: UUID { ref.id }
    var activity: ActivityKind { ref.session.activity }

    /// Needs you first, then work in progress, then finished, then idle.
    var rank: Int {
        switch activity {
        case .waiting: 0
        case .working: 1
        case .remoteWorking: 2
        case .attention: 3
        case .done: 4
        case .idle: 5
        }
    }

    /// How long it's been working or waiting ("6m"), or since it finished
    /// ("12m ago").
    func elapsed(now: Date) -> String? {
        let session = ref.session
        let since: Date?
        var suffix = ""
        switch activity {
        case .waiting, .working, .remoteWorking: since = session.since ?? session.promptAt
        case .done:
            since = session.stoppedAt
            suffix = " ago"
        default: since = nil
        }
        guard let since else { return nil }
        let seconds = max(0, now.timeIntervalSince(since))
        let text = switch seconds {
        case ..<60: "<1m"
        case ..<3600: "\(Int(seconds / 60))m"
        case ..<86400: "\(Int(seconds / 3600))h"
        default: "\(Int(seconds / 86400))d"
        }
        return text + suffix
    }

    var agentName: String { ref.session.agentName ?? "Claude" }

    /// What it's working on: the session's title, or your prompt when the
    /// title says nothing useful.
    var task: String? {
        let session = ref.session
        let cleaned = String(session.title.drop { !$0.isLetter && !$0.isNumber }).trimmingCharacters(in: .whitespaces)
        let plain = [agentName.lowercased(), "claude", "claude code", label?.lowercased() ?? ""]
        if !cleaned.isEmpty, !plain.contains(cleaned.lowercased()) { return cleaned }
        return session.prompt
    }

    /// Every open session on every Mac, the ones that need you first.
    static func all(_ model: AppModel) -> [OverviewItem] {
        let items = model.allSessions.map { ref in
            let sessions = ref.project.sessions
            let index = sessions.firstIndex { $0.id == ref.session.id }
            let label = sessions.count > 1 ? index.map { "\(ref.session.agentName ?? "Claude") \($0 + 1)" } : nil
            return OverviewItem(ref: ref, label: label)
        }
        // Stable within a rank: keep the Mac's sidebar order.
        return items.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
    }
}

/// The Mac's Overview: the day your agents have had, then every open
/// session as a card, the ones that need you first. Tapping a card opens
/// its session.
struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    /// 0 for today, 1 for yesterday, up to 6.
    @State private var daysBack = 0
    @State private var showsExplanation = false
    @State private var usageSheet: MacState?
    @AppStorage("next.usageExpanded") private var usageExpanded = true

    var body: some View {
        let items = OverviewItem.all(model)
        let data = dayData
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if model.macs.contains(where: { !$0.isConnected }) {
                    VStack(spacing: 8) { StaleBanner() }
                }
                queued
                if let data {
                    OverviewTimeline(data: data, open: { open($0, answering: false) })
                } else {
                    quiet
                }
                rightNow(items)
                if let data {
                    OverviewTiles(data: data)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 20) {
                            feed(data).frame(minWidth: 420, maxWidth: .infinity, alignment: .leading)
                            OverviewShares(data: data).frame(width: 320)
                        }
                        VStack(alignment: .leading, spacing: 20) {
                            feed(data)
                            OverviewShares(data: data)
                        }
                    }
                }
                planUsage
            }
            .padding(.horizontal, DK.Space.l)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .refreshable { for mac in model.macs { mac.connection.nudge() } }
        .canvas(forest: true)
        .navigationTitle("Overview")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("How this is counted", systemImage: "info.circle") { showsExplanation = true }
            }
        }
        .sheet(isPresented: $showsExplanation) { DayExplanationSheet() }
        .sheet(item: $usageSheet) { PlanUsageSheet(mac: $0) }
        // Asked again when the day changes and when a Mac comes back.
        .task(id: watchKey) {
            for mac in model.macs { mac.connection.session.send(.watchDay(daysBack: daysBack)) }
        }
        .onDisappear { for mac in model.macs { mac.connection.session.send(.unwatchDay) } }
    }

    private var watchKey: String {
        "\(daysBack)" + model.macs.filter(\.isConnected).map(\.id).joined(separator: ",")
    }

    /// The chosen day from every Mac that has sent it.
    private var dayData: OverviewDayData? {
        let days = model.macs.compactMap { mac in
            mac.day.flatMap { $0.daysBack == daysBack ? (mac: mac.id, day: $0) : nil }
        }
        return OverviewDayData(days: days, daysBack: daysBack)
    }

    // MARK: Header

    private var header: some View {
        let today = Calendar.current.startOfDay(for: .now)
        let day = Calendar.current.date(byAdding: .day, value: -daysBack, to: today) ?? today
        let date = Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            .font(.subheadline)
            .foregroundStyle(palette.inkMuted)
            .lineLimit(1)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                date
                Spacer(minLength: 12)
                OverviewDayTabs(daysBack: $daysBack)
            }
            VStack(alignment: .leading, spacing: 6) {
                date
                OverviewDayTabs(daysBack: $daysBack)
            }
        }
    }

    // MARK: The day

    private var quiet: some View {
        let reading = model.macs.contains { $0.isConnected && $0.day?.daysBack != daysBack }
        let reachable = model.macs.contains(where: \.isConnected)
        return HStack(spacing: 10) {
            if reading {
                ProgressView().controlSize(.small)
                Text("Reading the day…")
            } else if !reachable {
                Image(systemName: "moon.zzz")
                Text("The day is drawn here once your Mac is back.")
            } else {
                Image(systemName: "moon.zzz")
                Text(daysBack == 0 ? "No agent has worked yet today. When one does, its day is drawn here." : "No agent worked that day.")
            }
        }
        .font(.subheadline)
        .foregroundStyle(palette.inkMuted)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overviewPanel()
    }

    private func feed(_ data: OverviewDayData) -> some View {
        OverviewFeed(data: data, open: { open($0, answering: $1) }, canOpen: canOpen)
    }

    /// Only projects still on the Mac's list can be opened.
    private func canOpen(_ row: OverviewDayRow) -> Bool {
        !row.isClosed && model.mac(row.mac)?.project(row.row.id) != nil
    }

    private func open(_ row: OverviewDayRow, answering: Bool) {
        guard canOpen(row), let project = model.mac(row.mac)?.project(row.row.id) else { return }
        // Straight to the session that's waiting, when the news was that
        // one needs you.
        if answering, let waiting = project.sessions.first(where: { $0.activity == .waiting }) {
            router.open(.session(mac: row.mac, id: waiting.id))
        } else {
            router.open(.project(mac: row.mac, id: project.id))
        }
    }

    // MARK: Right now

    @ViewBuilder
    private func rightNow(_ items: [OverviewItem]) -> some View {
        if items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("No agent sessions")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                Text("Open an agent tab in any project and it shows up here.")
                    .font(.subheadline)
                    .foregroundStyle(palette.inkMuted)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overviewPanel()
        } else {
            VStack(alignment: .leading, spacing: 12) {
                sessionsHeading(items)
                // Cards start at the top of their row, not centered in it.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 14, alignment: .top)], spacing: 14) {
                    ForEach(items) { item in
                        OverviewCard(item: item, showsMac: model.macs.count > 1)
                    }
                }
            }
        }
    }

    private func sessionsHeading(_ items: [OverviewItem]) -> some View {
        let count = { (states: [ActivityKind]) in items.filter { states.contains($0.activity) }.count }
        let heading = OverviewHeading("Right now")
        let chips = HStack(spacing: 8) {
            CountChip(count: count([.waiting]), label: "needs you", color: palette.waiting, text: palette.waitingInk)
            CountChip(count: count([.working, .remoteWorking]), label: "working", color: palette.working, text: palette.workingInk)
            CountChip(count: count([.done]), label: "done", color: palette.done, text: DK.added)
            CountChip(count: count([.idle, .attention]), label: "idle", color: palette.inkMuted, text: palette.inkMuted)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                heading
                chips
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                heading
                chips
            }
            VStack(alignment: .leading, spacing: 8) {
                heading
                ScrollView(.horizontal, showsIndicators: false) { chips }
            }
        }
    }

    // MARK: Waiting to send, and plan usage

    @ViewBuilder
    private var queued: some View {
        let queued = model.macs.flatMap { mac in mac.pendingCommands().map { (mac, $0) } }
        if !queued.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                OverviewHeading("Waiting to send", count: queued.count)
                VStack(spacing: 0) {
                    ForEach(Array(queued.enumerated()), id: \.element.1.id) { index, entry in
                        if index > 0 { Divider().overlay(palette.hairline) }
                        HStack(spacing: 10) {
                            Image(systemName: "clock").foregroundStyle(palette.inkMuted)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.1.summary).font(.subheadline).foregroundStyle(palette.ink).lineLimit(2)
                                Text("For \(entry.0.name)").font(.caption).foregroundStyle(palette.inkMuted)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, 14)
                .overviewPanel()
            }
        }
    }

    @ViewBuilder
    private var planUsage: some View {
        ForEach(model.macs) { mac in
            if let usage = mac.planUsage, !usage.limits.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        OverviewHeading(model.macs.count > 1 ? "Plan usage on \(mac.name)" : "Plan usage")
                        Spacer(minLength: 8)
                        Button("Details") { usageSheet = mac }
                            .font(.subheadline)
                            .tint(palette.accent)
                    }
                    PlanUsageRow(usage: usage, expanded: usageExpanded, showsPace: true)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overviewPanel()
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation { usageExpanded.toggle() } }
                }
            }
        }
    }
}

// MARK: - Day tabs

/// Today and Yesterday as the Mac's underline tabs, with the rest of the
/// week behind Earlier.
private struct OverviewDayTabs: View {
    @Binding var daysBack: Int
    @Environment(\.companionPalette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            tab("Today", isSelected: daysBack == 0) { daysBack = 0 }
            tab("Yesterday", isSelected: daysBack == 1) { daysBack = 1 }
            Menu {
                ForEach(2..<7, id: \.self) { back in
                    Button(Self.weekday(back)) { daysBack = back }
                }
            } label: {
                label(daysBack > 1 ? Self.weekday(daysBack) : "Earlier", isSelected: daysBack > 1)
            }
            .accessibilityAddTraits(daysBack > 1 ? .isSelected : [])
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Day")
    }

    private static func weekday(_ back: Int) -> String {
        (Calendar.current.date(byAdding: .day, value: -back, to: .now) ?? .now).formatted(.dateTime.weekday(.wide))
    }

    private func tab(_ title: String, isSelected: Bool, select: @escaping () -> Void) -> some View {
        Button(action: select) { label(title, isSelected: isSelected) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func label(_ title: String, isSelected: Bool) -> some View {
        Text(title)
            .font(.subheadline.weight(isSelected ? .semibold : .regular))
            .foregroundStyle(isSelected ? palette.ink : palette.inkMuted)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if isSelected {
                    Rectangle().fill(palette.accent).frame(height: 2).padding(.horizontal, 4)
                }
            }
    }
}

// MARK: - Cards

private struct CountChip: View {
    let count: Int
    let label: String
    let color: Color
    let text: Color

    var body: some View {
        if count > 0 {
            Text("\(count) \(label)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .contentTransition(.numericText())
                .foregroundStyle(text)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(color.opacity(0.16)))
        }
    }
}

private struct OverviewCard: View {
    let item: OverviewItem
    let showsMac: Bool
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    @State private var reply = ""

    private var ref: SessionRef { item.ref }
    private var session: CompanionSession { ref.session }
    private var project: CompanionProject { ref.project }
    private var mac: MacState? { model.mac(ref.mac) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Tapping the top of the card opens the session. The rest
            // holds buttons and a text field that need their own taps.
            Button(action: open) {
                VStack(alignment: .leading, spacing: 8) {
                    headerRow
                    Text(item.task ?? (session.isStarting ? "Starting" : "Waiting for a prompt"))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(item.task == nil ? palette.inkMuted : palette.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let prompt = session.prompt, prompt != item.task {
                        Text("You: “\(prompt)”")
                            .font(.footnote)
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens this session")
            activityBox
            footer
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            // The color of what it's doing over the plate, as on the Mac.
            if let tint = palette.color(for: session.activity) {
                let shape = RoundedRectangle(cornerRadius: DK.Radius.card, style: .continuous)
                shape.fill(tint.opacity(0.10))
                shape.strokeBorder(tint.opacity(session.activity == .waiting ? 0.45 : 0.25))
            }
        }
        .overviewPanel(radius: DK.Radius.card)
        .accessibilityElement(children: .contain)
    }

    private func open() {
        router.open(.session(mac: ref.mac, id: session.id))
    }

    // MARK: Pieces

    private var headerRow: some View {
        let name = Text(project.repoName.isEmpty ? project.name : project.repoName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.ink)
            .lineLimit(1)
        let detail = Text(subtitle)
            .font(.footnote)
            .foregroundStyle(palette.inkMuted)
            .lineLimit(1)
            .truncationMode(.middle)
        return HStack(alignment: .top, spacing: 8) {
            CompanionProjectIcon(project: project, icon: icon, size: 20)
            // On one line where it fits, as on the Mac. Otherwise the
            // branch and pull request go under the name.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    name
                    if !subtitle.isEmpty { detail }
                }
                VStack(alignment: .leading, spacing: 1) {
                    name
                    if !subtitle.isEmpty { detail }
                }
            }
            Spacer(minLength: 4)
            stateLabel
            TimelineView(.periodic(from: .now, by: 15)) { context in
                if let text = item.elapsed(now: context.date) {
                    Text(text)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                        .fixedSize()
                }
            }
        }
    }

    /// An agent's worktree goes by its project's icon.
    private var icon: Data? {
        guard let mac else { return nil }
        return mac.icons[project.id] ?? project.parentID.flatMap { mac.icons[$0] }
    }

    /// "Claude 2 · camera-picker · PR #41"
    private var subtitle: String {
        var parts: [String] = []
        if let label = item.label { parts.append(label) }
        if let branch = project.branch, !branch.isEmpty { parts.append(branch) }
        if let pr = project.pullRequest {
            let checks = switch pr.checks {
            case .passing: " ✓"
            case .failing: " ✕"
            case .pending: " …"
            case .none: ""
            }
            parts.append("PR #\(pr.number)\(checks)")
        }
        if let deploy = project.deploy {
            let label = switch deploy.state {
            case .deploying: "Deploying…"
            case .succeeded: "Deployed ✓"
            case .failed: "Deploy failed ✕"
            }
            parts.append(label)
        }
        if showsMac { parts.append(ref.macName) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var stateLabel: some View {
        switch session.activity {
        case .waiting:
            StateLabel(symbol: "exclamationmark.circle", text: "Needs you", color: palette.waitingInk)
        case .working:
            StateLabel(symbol: "sparkle", text: "Working", color: palette.workingInk)
        case .remoteWorking:
            StateLabel(symbol: "network", text: "On \(session.remoteHost ?? "another machine")", color: palette.remoteInk)
        case .done:
            StateLabel(symbol: "checkmark.circle", text: "Done", color: DK.added)
        case .attention:
            StateLabel(symbol: "bell", text: "Attention", color: palette.attention)
        case .idle:
            StateLabel(symbol: nil, text: "Idle", color: palette.inkMuted)
        }
    }

    @ViewBuilder
    private var activityBox: some View {
        switch session.activity {
        case .waiting:
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.question ?? "\(item.agentName) is waiting for you")
                        .font(.footnote)
                        .foregroundStyle(palette.ink)
                        .lineLimit(4)
                    if let action = session.command ?? session.action {
                        Text(action)
                            .font(.footnote.monospaced())
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(3)
                    }
                }
                answers
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(box)
        case .working:
            if let action = session.action {
                Text("› \(action)")
                    .font(.footnote.monospaced())
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(box)
            }
        case .remoteWorking:
            Text("Working on \(session.remoteHost ?? "another machine"). Workbench sees its progress, not its prompts.")
                .font(.footnote)
                .foregroundStyle(palette.inkMuted)
        case .done:
            if let summary = session.summary {
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(palette.ink)
                    .lineLimit(3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(box)
            }
            if session.canReply { replyField }
        case .attention, .idle:
            EmptyView()
        }
    }

    private var box: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.ink.opacity(0.05))
    }

    /// Allow and Deny, Allow first in amber as on the Mac. Anything else
    /// (a question's choices, an answer on its way) is `QuickAnswers`.
    @ViewBuilder
    private var answers: some View {
        if session.isAllowOrDeny, let request = session.requestID, !hasAnswerOnItsWay {
            HStack(spacing: 10) {
                Button("Allow") { answer(true, request) }
                    .buttonStyle(.bench(.answer, .large, scale: 1.3, fullWidth: true))
                Button("Deny") { answer(false, request) }
                    .buttonStyle(.bench(.secondary, .large, scale: 1.3, fullWidth: true))
            }
        } else {
            QuickAnswers(ref: ref)
        }
    }

    /// True while an answer sent from here hasn't been taken yet, when
    /// `QuickAnswers` says where it stands.
    private var hasAnswerOnItsWay: Bool {
        guard let mac else { return false }
        return mac.deliveries(in: session.id).contains {
            $0.text == nil && Date.now.timeIntervalSince($0.created) < 30 && $0.state != .applied
        }
    }

    private func answer(_ allow: Bool, _ request: String) {
        mac?.perform(.answer(sessionID: session.id, requestID: request, allow: allow), chat: session.id)
        Haptics.tap()
    }

    /// Send the next prompt without leaving the Overview.
    private var replyField: some View {
        let empty = reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            TextField("Reply to \(item.agentName)…", text: $reply)
                .font(.subheadline)
                .foregroundStyle(palette.ink)
                .submitLabel(.send)
                .onSubmit(sendReply)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Capsule().fill(palette.raised))
                .overlay(Capsule().strokeBorder(palette.hairline))
            Button(action: sendReply) {
                Image(systemName: "paperplane.fill")
                    .font(.subheadline)
                    .foregroundStyle(empty ? palette.inkMuted.opacity(0.6) : palette.accent)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(empty)
            .accessibilityLabel("Send to \(item.agentName)")
        }
    }

    private func sendReply() {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let mac else { return }
        mac.perform(.reply(sessionID: session.id, text: text), chat: session.id, text: text)
        reply = ""
        Haptics.tap()
    }

    @ViewBuilder
    private var footer: some View {
        let added = project.uncommittedAdditions ?? 0
        let removed = project.uncommittedDeletions ?? 0
        let context: (tokens: Int, window: Int)? = session.contextTokens.flatMap { tokens in
            session.contextWindow.flatMap { $0 > 0 ? (tokens, $0) : nil }
        }
        if added + removed > 0 || context != nil {
            HStack(spacing: 10) {
                if added > 0 { Text("+\(added)").foregroundStyle(DK.added) }
                if removed > 0 { Text("−\(removed)").foregroundStyle(DK.error) }
                Spacer(minLength: 0)
                if let context { OverviewContextMeter(tokens: context.tokens, window: context.window) }
            }
            .font(.footnote.monospaced())
        }
    }
}

/// A small bar for how full a session's context window is, with
/// "84k / 200k" beside it. Turns amber, then red, as it nears the limit.
private struct OverviewContextMeter: View {
    let tokens: Int
    let window: Int
    @Environment(\.companionPalette) private var palette

    private var fraction: Double { min(1, max(0, Double(tokens) / Double(window))) }

    var body: some View {
        HStack(spacing: 6) {
            ZStack(alignment: .leading) {
                Capsule().fill(palette.ink.opacity(0.1))
                Capsule().fill(color).frame(width: max(3, 48 * fraction))
            }
            .frame(width: 48, height: 5)
            Text("\(shortTokens(tokens)) / \(shortTokens(window))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Context \(Int(fraction * 100)) percent full")
    }

    private var color: Color {
        switch fraction {
        case 0.85...: DK.error
        case 0.7...: palette.waitingInk
        default: palette.inkMuted
        }
    }
}

private struct StateLabel: View {
    let symbol: String?
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.caption2.weight(.bold))
            }
            Text(text).font(.footnote.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(color)
        .fixedSize()
    }
}

extension SyncCommand {
    /// A line about it, for lists of what's waiting.
    var summary: String {
        switch body {
        case .answer(_, _, let allow): allow ? "Allow" : "Deny"
        case .answerQuestions: "An answer"
        case .message(let message):
            switch message {
            case .reply(_, let text), .replyWithAttachments(_, let text, _): text
            case .newClaudeTab(_, let prompt): prompt ?? "A new session"
            case .newAgent(_, let prompt, let branch, _, _): "\(prompt) (\(branch))"
            case .startTasks(let tasks): tasks.count == 1 ? "1 task" : "\(tasks.count) tasks"
            default: "An action"
            }
        }
    }
}
