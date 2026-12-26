import AppKit
import BenchKit
import SwiftUI

/// The sidebar's Automations row, under the Overview. It counts the runs
/// waiting on you, or else the ones working.
struct AutomationsRow: View {
    @Environment(AppStore.self) private var store
    @Environment(Automations.self) private var automations

    var body: some View {
        let running = automations.runs.filter { $0.state == .running }
        SidebarPageRow(item: .automations, symbol: "clock", isSelected: store.showsAutomations,
                       waiting: running.filter(\.needsYou).count, working: running.filter { !$0.needsYou }.count,
                       help: "Prompts Workbench sends to an agent on a schedule") {
            store.showsAutomations = true
        }
    }
}

/// Where the page's automations live: on this Mac, or on a paired Mac
/// that the sidebar is showing.
@MainActor
struct AutomationsSource {
    struct Choice: Identifiable, Hashable {
        let id: UUID
        let name: String
    }

    /// The paired Mac's name, or nil for this Mac.
    var macName: String?
    var all: [Automation] = []
    var runs: [AutomationRun] = []
    /// The projects an automation can be for.
    var projects: [Choice] = []
    /// The agents to pick from, or empty when there's no choice to make.
    var agents: [AgentChoice] = []
    /// What "the one new tabs use" is called there.
    var standardAgent = "Claude"
    /// Which agent that is, when it's known.
    var standardAgentID: AgentID?
    /// What each agent there offers: the models and effort levels an
    /// automation can be given.
    var catalogs: [AgentID: AgentCatalog] = [:]
    /// The project a new automation starts in.
    var home: UUID?
    /// Something that Mac said went wrong.
    var problem: String?
    var projectName: (UUID) -> String? = { _ in nil }
    var icon: (UUID, CGFloat) -> AnyView? = { _, _ in nil }
    /// Saves one, and returns what's wrong with it when it's known at once.
    var save: (Automation) -> String? = { _ in nil }
    var setPaused: (Bool, UUID) -> Void = { _, _ in }
    var runNow: (UUID) -> Void = { _ in }
    var remove: (UUID) -> Void = { _ in }
    var canOpen: (AutomationRun) -> Bool = { _ in false }
    var open: (AutomationRun) -> Void = { _ in }

    struct AgentChoice: Identifiable, Hashable {
        let id: AgentID
        let name: String
    }

    func runs(of id: UUID) -> [AutomationRun] { runs.filter { $0.automationID == id } }

    /// What an automation's agent offers, or nil when that Mac hasn't said.
    func catalog(for agent: AgentID?) -> AgentCatalog? {
        (agent ?? standardAgentID).flatMap { catalogs[$0] }
    }

    /// "Opus, High" for an automation given a model or an effort.
    func modelSummary(of automation: Automation) -> String? {
        automation.modelSummary(models: catalog(for: automation.agent)?.models ?? [])
    }

    /// This Mac's.
    static func local(store: AppStore, automations: Automations, icons: ProjectIcons) -> AutomationsSource {
        var source = AutomationsSource()
        source.all = automations.all
        source.runs = automations.runs
        source.projects = store.projects.filter { !$0.isWorktree }.map { Choice(id: $0.id, name: $0.name) }
        source.agents = Agents.offered.count > 1 ? Agents.offered.map { AgentChoice(id: $0.id, name: $0.name) } : []
        source.standardAgent = Agents.standard.name
        source.standardAgentID = Agents.standard.id
        source.catalogs = Dictionary(Agents.offered.map { ($0.id, $0.catalog) }, uniquingKeysWith: { first, _ in first })
        source.home = store.selectedProjectID.map { store.rootID(of: $0) } ?? source.projects.first?.id
        source.projectName = { store.project($0)?.name }
        source.icon = { id, size in
            store.project(id).map { AnyView(ProjectIcon(project: $0, image: icons.image(for: $0), size: size)) }
        }
        source.save = { automations.save($0) }
        source.setPaused = { automations.setPaused($0, id: $1) }
        source.runNow = { id in Task { await automations.runNow(id) } }
        source.remove = { automations.remove($0) }
        source.canOpen = { run in run.projectID.flatMap { store.project($0) } != nil }
        source.open = { run in
            guard let projectID = run.projectID, let project = store.project(projectID) else { return }
            store.selectedProjectID = projectID
            if let tabID = run.tabID, project.tabs.contains(where: { $0.id == tabID }) { store.selectTab(tabID, in: projectID) }
        }
        return source
    }

    /// A paired Mac's, through its connection.
    static func remote(host: String, client: CompanionClient, name: String, store: AppStore) -> AutomationsSource {
        var source = AutomationsSource(macName: name)
        let list = client.automations
        let snapshot = client.snapshot
        source.all = list?.automations ?? []
        source.runs = list?.runs ?? []
        source.projects = (snapshot?.topLevel ?? []).map { Choice(id: $0.id, name: $0.name) }
        // That Mac's agents, its default first.
        let agents = snapshot?.agents ?? []
        source.agents = agents.count > 1 ? agents.map { AgentChoice(id: $0.id, name: $0.name) } : []
        if let standard = agents.first {
            source.standardAgent = standard.name
            source.standardAgentID = standard.id
        }
        source.catalogs = Dictionary(agents.compactMap { agent in agent.catalog.map { (agent.id, $0) } }, uniquingKeysWith: { first, _ in first })
        source.home = store.selectedRemote.flatMap { selected in
            snapshot?.projects.first { $0.id == selected.projectID }.map { $0.parentID ?? $0.id }
        } ?? source.projects.first?.id
        source.problem = client.lastProblem
        source.projectName = { id in snapshot?.projects.first { $0.id == id }?.name }
        source.icon = { id, size in
            snapshot?.projects.first { $0.id == id }.map {
                AnyView(CompanionProjectIcon(project: $0, icon: client.icons[$0.parentID ?? $0.id], size: size, outlined: true))
            }
        }
        source.save = { client.saveAutomation($0); return nil }
        source.setPaused = { client.setAutomationPaused($0, id: $1) }
        source.runNow = { client.runAutomation($0) }
        source.remove = { client.removeAutomation($0) }
        source.canOpen = { run in run.projectID.map { id in snapshot?.projects.contains { $0.id == id } == true } ?? false }
        source.open = { run in
            guard let projectID = run.projectID else { return }
            store.selectedRemote = RemoteSelection(host: host, projectID: projectID)
        }
        return source
    }
}

/// Your automations: each with its schedule, how its last run went, a
/// switch to pause it, and its earlier runs underneath when opened.
struct AutomationsView: View {
    @Environment(AppStore.self) private var store
    @Environment(Automations.self) private var local
    @Environment(ProjectIcons.self) private var icons
    @Environment(RemoteMacs.self) private var macs
    @State private var draft: AutomationDraft?
    @State private var opened: Set<UUID> = []
    @State private var removing: Automation?

    /// The paired Mac in the sidebar when it has automations to show,
    /// else this Mac.
    private var automations: AutomationsSource {
        if let host = store.sidebarHost, let client = macs.client(for: host), client.canAutomate {
            return .remote(host: host, client: client, name: macs.name(for: host), store: store)
        }
        return .local(store: store, automations: local, icons: icons)
    }

    var body: some View {
        let automations = automations
        return page(automations)
    }

    private func page(_ automations: AutomationsSource) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header(automations)
                if let problem = automations.problem {
                    Text(problem)
                        .font(.ui(size: 12))
                        .foregroundStyle(Theme.Status.failed)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if automations.all.isEmpty {
                    EmptyState(title: "No Automations Yet",
                               message: "Have an agent do something on a schedule, like summarizing open pull requests every morning or updating dependencies every Monday.",
                               symbol: "clock", actionTitle: automations.home == nil ? nil : "New Automation") { new(automations) }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else {
                    VStack(spacing: 10) {
                        ForEach(automations.all) { row($0, in: automations) }
                    }
                    Text(automations.macName.map { "Workbench doesn't wake a sleeping Mac. A time \($0) sleeps through runs once when it wakes." }
                         ?? "Workbench doesn't wake a sleeping Mac. A time it sleeps through runs once when it wakes.")
                        .font(.ui(size: Theme.TypeScale.meta))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(28)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Theme.Motion.layout, value: opened)
            .animation(Theme.Motion.layout, value: automations.all.map(\.id))
        }
        .background(TerminalTheme.shared.canvas)
        .navigationTitle("Automations")
        .sheet(item: $draft) { AutomationSheet(draft: $0, source: automations) }
        #if DEBUG
        // BENCH_NEW_AUTOMATION=1 opens the New Automation sheet with the
        // page, for checking its layout.
        .onAppear {
            if ProcessInfo.processInfo.environment["BENCH_NEW_AUTOMATION"] != nil { new(automations) }
        }
        #endif
        .confirmationDialog("Delete “\(removing?.name ?? "")”?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Delete", role: .destructive) {
                if let removing { automations.remove(removing.id) }
                removing = nil
            }
        } message: {
            Text("Its history goes too. Agents it already started stay where they are.")
        }
    }

    private func header(_ automations: AutomationsSource) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Automations")
                    .font(.ui(size: Theme.TypeScale.page, weight: .semibold))
                Text(automations.macName.map { "Prompts Workbench on \($0) sends to a new agent on a schedule." }
                     ?? "Prompts Workbench sends to a new agent on a schedule.")
                    .font(.ui(size: Theme.TypeScale.ui))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if !automations.all.isEmpty, automations.home != nil {
                Button("New Automation") { new(automations) }
                    .buttonStyle(.prominent)
            }
        }
    }

    private func new(_ automations: AutomationsSource) {
        // In the project you were last in, when it can have automations.
        guard let home = automations.home else { return }
        draft = AutomationDraft(projectID: home)
    }

    /// The switch. One that ended needs a new end date to come back, so
    /// turning it on opens it with one filled in.
    private func turn(_ on: Bool, _ automation: Automation, in automations: AutomationsSource) {
        if on, automation.hasEnded() {
            draft = AutomationDraft(restarting: automation)
        } else {
            automations.setPaused(!on, automation.id)
        }
    }

    // MARK: A row

    private func row(_ automation: Automation, in automations: AutomationsSource) -> some View {
        let projectName = automations.projectName(automation.projectID)
        let runs = automations.runs(of: automation.id)
        let isOpen = opened.contains(automation.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                if let icon = automations.icon(automation.projectID, 30) {
                    icon.accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    (Text(automation.name).font(.ui(size: 13, weight: .semibold))
                        + Text("  " + ([projectName ?? "Project removed", automation.schedule.summary()]
                                       + [automations.modelSummary(of: automation)].compactMap { $0 }).joined(separator: " · "))
                        .font(.ui(size: 12)).foregroundStyle(.secondary))
                        .lineLimit(2)
                    AutomationStatusLine(automation: automation, run: runs.first)
                }
                Spacer(minLength: 8)
                Menu {
                    Button("Run Now") { automations.runNow(automation.id) }
                    Button("Edit…") { draft = AutomationDraft(automation) }
                    Divider()
                    Button("Delete…", role: .destructive) { removing = automation }
                } label: {
                    Image(benchSymbol: "ellipsis.circle")
                        .font(.ui(size: 14))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More for \(automation.name)")
                Toggle("On", isOn: Binding(get: { !automation.isPaused },
                                           set: { turn($0, automation, in: automations) }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .help(automation.hasEnded() ? "Ended. Turn on to pick a new end date."
                          : automation.isPaused ? "Paused. Turn on to run on schedule again." : "Runs on schedule. Turn off to pause.")
                    .accessibilityLabel("\(automation.name) runs on schedule")
            }
            .padding(14)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !runs.isEmpty else { return }
                if isOpen { opened.remove(automation.id) } else { opened.insert(automation.id) }
            }
            .help(runs.isEmpty ? "" : isOpen ? "Hide its runs" : "Show its runs")
            if isOpen {
                Theme.Fill.hairline.frame(height: 1)
                VStack(spacing: 0) {
                    ForEach(runs.prefix(10)) { runRow($0, in: automations) }
                }
                .padding(.vertical, 4)
                .transition(.opacity)
            }
        }
        .card()
        .opacity(automation.isPaused ? 0.7 : 1)
    }

    /// One earlier run: when, how it went, and a way to its session.
    private func runRow(_ run: AutomationRun, in automations: AutomationsSource) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Automations.when(run.started).capitalizedFirst)
                .font(.ui(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 150, alignment: .leading)
            Text(AutomationWords.outcome(of: run))
                .font(.ui(size: 12))
                .foregroundStyle(AutomationWords.color(of: run))
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            if automations.canOpen(run) {
                Button("Open") { automations.open(run) }
                    .buttonStyle(.secondary)
                    .controlSize(.small)
                    .help("Go to this run's session")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

/// The line under an automation's name: how its last run went, and when
/// the next one is.
private struct AutomationStatusLine: View {
    let automation: Automation
    let run: AutomationRun?

    var body: some View {
        // The next time moves on by itself, so the line is redrawn each minute.
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            VStack(alignment: .leading, spacing: 2) {
                if let run {
                    Text("\(Automations.when(run.started).capitalizedFirst). \(AutomationWords.outcome(of: run))")
                        .font(.ui(size: 12))
                        .foregroundStyle(AutomationWords.color(of: run))
                        .lineLimit(2)
                }
                if let reason = automation.pausedReason {
                    Text(reason + " Turn it back on once it's fixed.")
                        .font(.ui(size: Theme.TypeScale.meta))
                        .foregroundStyle(Theme.Status.failed)
                } else {
                    Text(AutomationWording.next(for: automation, hasRun: run != nil))
                        .font(.ui(size: Theme.TypeScale.meta))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }
}

/// How a run is put into words.
enum AutomationWords {
    static func outcome(of run: AutomationRun) -> String { AutomationWording.outcome(of: run) }

    static func color(of run: AutomationRun) -> Color {
        switch run.state {
        case .running: run.needsYou ? Theme.Status.waiting : Theme.Status.working
        case .failed: Theme.Status.failed
        case .finished: run.lateBy == nil ? .secondary : Theme.Status.waiting
        case .skipped: .secondary
        }
    }
}

extension String {
    /// "today at 7:00" as "Today at 7:00", for the start of a line.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: The sheet

/// An automation as the sheet edits it.
struct AutomationDraft: Identifiable {
    enum Often: String, CaseIterable, Identifiable {
        case hour = "Every hour", day = "Every day", weekday = "Weekdays", week = "Every week", month = "Every month"
        var id: String { rawValue }
    }

    let id = UUID()
    /// The automation being changed, or nil for a new one.
    var editing: Automation?
    var name = ""
    var prompt = ""
    var projectID: UUID
    var agent: AgentID?
    /// The model and effort it runs on, or nil for the agent's own.
    var model: String?
    var effort: EffortLevel?
    var often = Often.weekday
    /// 1 is Sunday.
    var weekday = 2
    var monthDay = 1
    var hour = 7
    var minute = 0
    /// The last day it runs, or nil to keep going.
    var lastDay: CalendarDay?
    var place = Automation.Place.branch
    var catchesUp = true
    var usageLimit: Int? = Automation.standardUsageLimit

    init(projectID: UUID) {
        self.projectID = projectID
    }

    init(_ automation: Automation) {
        editing = automation
        name = automation.name
        prompt = automation.prompt
        projectID = automation.projectID
        agent = automation.agent
        model = automation.model
        effort = automation.effort
        place = automation.place
        lastDay = automation.lastDay
        catchesUp = automation.catchesUp
        usageLimit = automation.usageLimit
        hour = automation.schedule.hour
        minute = automation.schedule.minute
        switch automation.schedule.every {
        case .hour: often = .hour
        case .day: often = .day
        case .weekday: often = .weekday
        case .week(let day):
            often = .week
            weekday = day
        case .month(let day):
            often = .month
            monthDay = day
        }
    }

    /// One that ended, opened to start it again for another month.
    init(restarting automation: Automation) {
        self.init(automation)
        lastDay = Self.monthFromNow
    }

    /// Where a new end date starts out.
    static var monthFromNow: CalendarDay {
        CalendarDay(Calendar.current.date(byAdding: .month, value: 1, to: .now) ?? .now)
    }

    /// Whether saving turns it back on: it had ended, and now has an end
    /// date still to come, or none.
    var restarts: Bool {
        editing?.hasEnded() == true && lastDay.map { $0 >= CalendarDay(.now) } ?? true
    }

    /// What saving would make of it.
    var automation: Automation {
        var automation = editing ?? Automation(name: "", prompt: "", projectID: projectID, schedule: schedule)
        automation.name = resolvedName
        automation.prompt = prompt
        automation.projectID = projectID
        automation.agent = agent
        automation.model = model
        automation.effort = effort
        automation.schedule = schedule
        automation.lastDay = lastDay
        automation.place = place
        automation.catchesUp = catchesUp
        automation.usageLimit = usageLimit
        if restarts { automation.setPaused(false) }
        return automation
    }

    var schedule: AutomationSchedule {
        switch often {
        case .hour: AutomationSchedule(every: .hour, minute: minute)
        case .day: AutomationSchedule(every: .day, hour: hour, minute: minute)
        case .weekday: AutomationSchedule(every: .weekday, hour: hour, minute: minute)
        case .week: AutomationSchedule(every: .week(weekday: weekday), hour: hour, minute: minute)
        case .month: AutomationSchedule(every: .month(day: monthDay), hour: hour, minute: minute)
        }
    }

    /// Drops a model or an effort the agent now picked doesn't have, so
    /// one agent's model is never handed to another.
    mutating func keepOnly(whatIsIn catalog: AgentCatalog?) {
        if let model, catalog?.models.contains(where: { $0.alias == model }) != true { self.model = nil }
        if let effort, catalog?.efforts.contains(effort) != true { self.effort = nil }
    }

    /// The name it will go by: what was typed, or one from the prompt.
    var resolvedName: String {
        name.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? Automation.suggestedName(from: prompt)
    }
}

/// Makes an automation or changes one: what to say, where, and when.
struct AutomationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: AutomationDraft
    /// Where it's saved: this Mac, or a paired one.
    let source: AutomationsSource
    @State private var error: String?
    @FocusState private var promptFocused: Bool

    private static let hairline = Color.primary.opacity(0.09)

    private var agentName: String {
        draft.agent.flatMap { id in source.agents.first { $0.id == id }?.name } ?? source.standardAgent
    }

    /// What the agent picked offers.
    private var catalog: AgentCatalog? { source.catalog(for: draft.agent) }

    /// The models to pick from: the agent's, and the one it already has
    /// when that isn't among them, like a full name given to `bench schedule`.
    private var models: [ModelChoice] {
        let listed = catalog?.models ?? []
        guard let model = draft.model, !listed.contains(where: { $0.alias == model }) else { return listed }
        return listed + [ModelChoice(alias: model, name: model)]
    }

    /// The effort levels to pick from, with the one it already has.
    private var efforts: [EffortLevel] {
        let listed = catalog?.efforts ?? []
        guard let effort = draft.effort, !listed.contains(effort) else { return listed }
        return EffortLevel.allCases.filter { listed.contains($0) || $0 == effort }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: draft.editing == nil ? "New Automation" : "Edit Automation",
                        detail: source.macName.map { "Workbench on \($0) sends this to a new agent each time. It starts fresh, so say everything it needs to know." }
                            ?? "Workbench sends this to a new agent each time. It starts fresh, so say everything it needs to know.")
            prompt
            details
            if let error {
                Text(error)
                    .font(.ui(size: 12))
                    .foregroundStyle(Theme.Status.failed)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            HStack(spacing: 8) {
                Text(firstRun)
                    .font(.ui(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Button("Cancel") { dismiss() }
                    .buttonStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                Button(draft.editing == nil ? "Add Automation" : draft.restarts ? "Save and Turn On" : "Save") { save() }
                    .buttonStyle(.prominent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .animation(Theme.Motion.state, value: error)
        .animation(Theme.Motion.state, value: draft.often)
        .animation(Theme.Motion.state, value: draft.lastDay == nil)
        .onChange(of: draft.agent) { _, _ in draft.keepOnly(whatIsIn: catalog) }
        .sheetFrame(.regular)
        .onAppear { promptFocused = draft.editing == nil }
    }

    private var firstRun: String {
        if draft.editing?.hasEnded() == true, !draft.restarts { return "Ended. Pick a new end date to turn it back on." }
        guard let next = draft.schedule.next(after: .now) else { return "" }
        if let lastDay = draft.lastDay, CalendarDay(next) > lastDay { return "It ends before its next run" }
        return (draft.editing == nil ? "First run " : "Next run ") + Automations.when(next)
    }

    private var prompt: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return TextEditor(text: $draft.prompt)
            .font(.ui(size: 13))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 7)
            .padding(.vertical, 9)
            .frame(height: 112)
            .overlay(alignment: .topLeading) {
                if draft.prompt.isEmpty {
                    Text("What should \(agentName) do each time?")
                        .font(.ui(size: 13))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 12)
                        .padding(.top, 9)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .focused($promptFocused)
            .tabMovesFocus()
            .accessibilityLabel("What should \(agentName) do each time?")
            .background(TerminalTheme.shared.sheetField, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(promptFocused ? 0.3 : 0.12)))
            .animation(Theme.Motion.hover, value: promptFocused)
    }

    private var details: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return VStack(spacing: 0) {
            row("Name", symbol: "pencil") {
                TextField("Name", text: $draft.name,
                          prompt: Text(draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Named from the prompt" : draft.resolvedName)
                              .foregroundStyle(.tertiary))
                    .textFieldStyle(.plain)
                    .font(.ui(size: 12))
                    .accessibilityLabel("Name")
            }
            Self.hairline.frame(height: 1)
            row("Project", symbol: "folder") {
                Picker("Project", selection: $draft.projectID) {
                    ForEach(source.projects) { Text($0.name).tag($0.id) }
                }
                .choice()
                Spacer(minLength: 0)
            }
            if !source.agents.isEmpty {
                Self.hairline.frame(height: 1)
                row("Agent", symbol: "sparkles") {
                    Picker("Agent", selection: $draft.agent) {
                        Text("The one new tabs use (\(source.standardAgent))").tag(AgentID?.none)
                        ForEach(source.agents) { Text($0.name).tag(AgentID?.some($0.id)) }
                    }
                    .choice()
                    Spacer(minLength: 0)
                }
            }
            if !models.isEmpty || !efforts.isEmpty {
                Self.hairline.frame(height: 1)
                row("Model", symbol: "cpu") {
                    if !models.isEmpty {
                        Picker("Model", selection: $draft.model) {
                            Text("The one new tabs use").tag(String?.none)
                            ForEach(models) { Text($0.name).tag(String?.some($0.alias)) }
                        }
                        .choice()
                        .help("The model each run starts on. Left alone, it's whichever one \(agentName) starts new tabs on.")
                    }
                    if !efforts.isEmpty {
                        Picker("Effort", selection: $draft.effort) {
                            Text("Usual effort").tag(EffortLevel?.none)
                            ForEach(efforts) { Text("\($0.name) effort").tag(EffortLevel?.some($0)) }
                        }
                        .choice()
                        .help("How hard it thinks on each run. Left alone, it's the effort \(agentName) has saved for the model.")
                    }
                    Spacer(minLength: 0)
                }
            }
            Self.hairline.frame(height: 1)
            row("Runs", symbol: "clock") {
                Picker("How often", selection: $draft.often) {
                    ForEach(AutomationDraft.Often.allCases) { Text($0.rawValue).tag($0) }
                }
                .choice()
                switch draft.often {
                case .week:
                    Text("on").foregroundStyle(.secondary)
                    Picker("Day", selection: $draft.weekday) {
                        ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                    }
                    .choice()
                case .month:
                    Text("on the").foregroundStyle(.secondary)
                    Picker("Day of the month", selection: $draft.monthDay) {
                        ForEach(1...28, id: \.self) { Text(AutomationWords.ordinal($0)).tag($0) }
                    }
                    .choice()
                default:
                    EmptyView()
                }
                Text("at").foregroundStyle(.secondary)
                if draft.often == .hour {
                    Picker("Minute", selection: $draft.minute) {
                        ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text(String(format: ":%02d", $0)).tag($0) }
                    }
                    .choice()
                } else {
                    DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .controlSize(.small)
                        .fixedSize()
                }
                Spacer(minLength: 0)
            }
            Self.hairline.frame(height: 1)
            row("Ends", symbol: "calendar") {
                Picker("Ends", selection: hasLastDay) {
                    Text("Never").tag(false)
                    Text("After").tag(true)
                }
                .choice()
                if let lastDay = draft.lastDay {
                    DatePicker("Last day", selection: lastDate, in: min(lastDay, CalendarDay(.now)).start()..., displayedComponents: .date)
                        .labelsHidden()
                        .controlSize(.small)
                        .fixedSize()
                        .help("The last day it runs. After that it turns off, and you can start it again with a new date.")
                }
                Spacer(minLength: 0)
            }
            Self.hairline.frame(height: 1)
            row("Works in", symbol: "arrow.triangle.branch") {
                Picker("Works in", selection: $draft.place) {
                    ForEach(Automation.Place.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .choice()
                Spacer(minLength: 0)
            }
            Self.hairline.frame(height: 1)
            row("If missed", symbol: "arrow.clockwise") {
                Picker("If it misses its time", selection: $draft.catchesUp) {
                    Text(source.macName.map { "Run when \($0) wakes" } ?? "Run when this Mac wakes").tag(true)
                    Text("Skip that run").tag(false)
                }
                .choice()
                Spacer(minLength: 0)
            }
            Self.hairline.frame(height: 1)
            row("Plan", symbol: "bolt") {
                Picker("Plan limit", selection: $draft.usageLimit) {
                    Text("Run whatever is left").tag(Int?.none)
                    ForEach([50, 70, 80, 90], id: \.self) { Text("Skip when \($0)% is used").tag(Int?.some($0)) }
                }
                .choice()
                Spacer(minLength: 0)
            }
            Self.hairline.frame(height: 1)
            Text((draft.place == .branch
                  ? "Each run gets its own branch and worktree, like any agent, so it can change files and open a pull request."
                  : "Each run is a new tab in the project's own folder. Best for jobs that only read and report.")
                 + (models.first { $0.alias == draft.model }?.usesLimitsFaster == true ? " " + ModelChoice.usesLimitsFasterHelp : ""))
                .font(.ui(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
        }
        .font(.ui(size: 12))
        .background(TerminalTheme.shared.sheetField, in: shape)
        .overlay(shape.strokeBorder(Self.hairline))
    }

    /// The time of day as a date, which is what the time field edits.
    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: draft.hour, minute: draft.minute)) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            draft.hour = parts.hour ?? draft.hour
            draft.minute = parts.minute ?? draft.minute
        }
    }

    private var hasLastDay: Binding<Bool> {
        Binding { draft.lastDay != nil } set: { draft.lastDay = $0 ? draft.lastDay ?? AutomationDraft.monthFromNow : nil }
    }

    /// The last day as a date, which is what the date field edits.
    private var lastDate: Binding<Date> {
        Binding { (draft.lastDay ?? AutomationDraft.monthFromNow).start() } set: { draft.lastDay = CalendarDay($0) }
    }

    private func row<Value: View>(_ label: String, symbol: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(spacing: 8) {
            Image(benchSymbol: symbol)
                .font(.ui(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            value()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
    }

    private func save() {
        if let problem = source.save(draft.automation) {
            error = problem
            return
        }
        dismiss()
    }
}

extension AutomationWords {
    /// "1st", "22nd".
    static func ordinal(_ day: Int) -> String {
        switch (day % 10, day % 100) {
        case (_, 11...13): "\(day)th"
        case (1, _): "\(day)st"
        case (2, _): "\(day)nd"
        case (3, _): "\(day)rd"
        default: "\(day)th"
        }
    }
}

private extension View {
    /// A menu of choices in a row of the sheet, as wide as what's picked.
    func choice() -> some View {
        pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
    }
}
