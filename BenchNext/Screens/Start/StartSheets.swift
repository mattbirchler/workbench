import BenchKit
import SwiftUI

/// The Mac's Brain Dump: say or type everything on your mind and the Mac
/// splits it into tasks, each for the project it belongs to.
struct BrainDumpSheet: View {
    let request: Router.BrainDumpRequest
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionPalette) private var palette
    @State private var text = ""
    @State private var macID: String?
    @State private var dictation = Dictation()
    @State private var splitting = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What's on your mind?", text: $text, axis: .vertical)
                        .lineLimit(5...14)
                        .focused($focused)
                    HStack {
                        TalkButton(dictation: dictation) { dictation.prefix = text.isEmpty ? "" : text + " " }
                        Text(dictation.isListening ? "Listening" : "Hold to talk").font(.footnote).foregroundStyle(palette.inkMuted)
                        Spacer()
                    }
                } footer: {
                    Text("List everything you want done. \(mac?.name ?? "Your Mac") sorts it into tasks, one agent each, for you to check before anything starts.")
                }
                if model.macs.count > 1 {
                    Section {
                        Picker("Mac", selection: $macID) {
                            ForEach(model.macs) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                }
                if let mac, !mac.isConnected {
                    Section {
                        Label("\(mac.name) isn't reachable right now, and it's the Mac that sorts the tasks.", systemImage: "moon.zzz")
                            .font(.footnote).foregroundStyle(palette.inkMuted)
                    }
                } else if let mac, !mac.features.contains(CompanionFeature.sendTasks) {
                    Section {
                        Label("Update Workbench on \(mac.name) to use Brain Dump.", systemImage: "arrow.down.circle")
                            .font(.footnote).foregroundStyle(palette.inkMuted)
                    }
                }
            }
            .navigationTitle("Brain Dump")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sort Into Tasks") { splitting = true }
                        .disabled(!canSplit)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .navigationDestination(isPresented: $splitting) {
                if let mac { SplitTasksScreen(mac: mac, message: text) { dismiss() } }
            }
        }
        .onAppear {
            text = request.text
            macID = request.mac ?? model.macs.first?.id
            focused = true
        }
        .onChange(of: dictation.text) { _, said in if !said.isEmpty { text = dictation.prefix + said } }
    }

    private var mac: MacState? { macID.flatMap(model.mac) ?? model.macs.first }

    private var canSplit: Bool {
        guard let mac, mac.isConnected, mac.features.contains(CompanionFeature.sendTasks) else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// The Mac's New Agent sheet: what to work on, the branch it gets, and
/// where that branch starts from.
struct NewAgentSheet: View {
    let mac: MacState
    let projectID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionPalette) private var palette
    @State private var prompt = ""
    @State private var branch = ""
    @State private var branchIsOwn = false
    @State private var base: String?
    @State private var ticket: LinearIssue?
    @State private var pickingTicket = false
    @State private var dictation = Dictation()
    @FocusState private var focused: Bool

    var body: some View {
        let project = mac.project(projectID)
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        if let project { ProjectIcon(mac: mac, project: project, size: 36) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("New Agent in \(project?.name ?? "this project")").font(.headline).foregroundStyle(palette.ink)
                            Text("Claude works in its own copy of the repo on a new branch, so it won't touch your checkout or other agents.")
                                .font(.footnote).foregroundStyle(palette.inkMuted)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                }
                Section {
                    TextField("What should Claude work on?", text: $prompt, axis: .vertical)
                        .lineLimit(4...10)
                        .focused($focused)
                    HStack(spacing: 14) {
                        TalkButton(dictation: dictation) { dictation.prefix = prompt.isEmpty ? "" : prompt + " " }
                        if mac.features.contains(CompanionFeature.linearScopes) {
                            if let ticket {
                                Button { self.ticket = nil } label: {
                                    Label("\(ticket.identifier)", systemImage: "xmark.circle.fill").labelStyle(.titleAndIcon)
                                }
                                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                                .accessibilityLabel("Remove \(ticket.identifier)")
                            } else {
                                Button { pickingTicket = true } label: { Label("From Linear", systemImage: "ticket") }
                                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                            }
                        }
                        Spacer()
                    }
                    .font(.footnote)
                }
                Section {
                    LabeledContent {
                        TextField("feat/my-change", text: Binding(get: { branch }, set: { branch = $0; branchIsOwn = !$0.isEmpty }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.callout.monospaced())
                            .multilineTextAlignment(.trailing)
                    } label: { Label("Branch", systemImage: "arrow.triangle.branch") }
                    Picker(selection: $base) {
                        Text("Default branch").tag(String?.none)
                        ForEach(bases(project), id: \.self) { Text($0).tag(Optional($0)) }
                    } label: { Label("Starts from", systemImage: "arrow.turn.down.right") }
                } footer: {
                    if let mac = Optional(mac), !mac.isConnected {
                        Text("\(mac.name) isn't reachable. This is saved and starts as soon as it's back.")
                    }
                }
            }
            .navigationTitle("New Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start Agent", action: start)
                        .disabled(!canStart)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .navigationDestination(isPresented: $pickingTicket) {
                TicketPicker(mac: mac) { issue in
                    ticket = issue
                    if !branchIsOwn { branch = issue.branchName }
                    pickingTicket = false
                }
            }
        }
        .onAppear { focused = true }
        .onChange(of: dictation.text) { _, said in if !said.isEmpty { prompt = dictation.prefix + said } }
        .onChange(of: prompt) { _, new in if !branchIsOwn, ticket == nil { branch = Self.branch(for: new) } }
    }

    private var canStart: Bool {
        ticket != nil || !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The branches worth offering besides the default: the one checked
    /// out, and each agent's.
    private func bases(_ project: CompanionProject?) -> [String] {
        var names: [String] = []
        if let branch = project?.branch, branch != project?.defaultBranch { names.append(branch) }
        for worktree in mac.snapshot.worktrees(of: projectID) {
            if let branch = worktree.branch, !names.contains(branch) { names.append(branch) }
        }
        return names
    }

    private func start() {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        mac.perform(.newAgent(parentID: projectID, prompt: text, branch: branch.trimmingCharacters(in: .whitespaces),
                              base: base, ticket: ticket?.identifier))
        Haptics.done()
        dismiss()
    }

    static func branch(for text: String) -> String {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.prefix(5)
        return words.isEmpty ? "" : "feat/" + words.joined(separator: "-")
    }
}

/// One of your Linear tickets, for a new agent to start from.
private struct TicketPicker: View {
    let mac: MacState
    let pick: (LinearIssue) -> Void
    @Environment(\.companionPalette) private var palette
    @State private var query = ""

    var body: some View {
        List {
            if let list = mac.tickets {
                if let problem = list.problem { Text(problem).foregroundStyle(DK.error) }
                let shown = list.issues.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.identifier.localizedCaseInsensitiveContains(query) }
                if shown.isEmpty, list.problem == nil { Text("No tickets.").foregroundStyle(palette.inkMuted) }
                ForEach(shown, id: \.identifier) { issue in
                    Button { pick(issue) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(issue.title).foregroundStyle(palette.ink)
                            Text(list.running[issue.identifier] != nil ? "\(issue.identifier) · \(issue.state) · Agent on it" : "\(issue.identifier) · \(issue.state)")
                                .font(.caption).foregroundStyle(palette.inkMuted)
                        }
                    }
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading from \(mac.name)…").foregroundStyle(palette.inkMuted)
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle("From Linear")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { mac.ask(.linearTickets()) }
    }
}

/// One message, split by the Mac into tasks to review and start together.
struct SplitTasksScreen: View {
    let mac: MacState
    let message: String
    let done: () -> Void
    @Environment(\.companionPalette) private var palette
    @State private var tasks: [DraftTask] = []
    @State private var asked = false

    var body: some View {
        List {
            if let result = mac.taskSplit, result.message == message {
                if let problem = result.problem { Text(problem).foregroundStyle(DK.error) }
                ForEach($tasks) { $task in
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Task", text: $task.prompt, axis: .vertical).font(.body)
                        Picker("Project", selection: $task.projectID) {
                            Text("Choose").tag(UUID?.none)
                            ForEach(result.projects, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                        }
                        TextField("Branch", text: $task.branch).font(.caption.monospaced()).textInputAutocapitalization(.never)
                        if let unsure = task.unsure { Text(unsure).font(.caption).foregroundStyle(palette.waiting) }
                    }
                }
                .onDelete { tasks.remove(atOffsets: $0) }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Splitting on \(mac.name)…").foregroundStyle(palette.inkMuted)
                }
            }
        }
        .navigationTitle("Tasks")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Start \(tasks.count)") {
                    mac.perform(.startTasks(tasks))
                    Haptics.done()
                    done()
                }
                .disabled(tasks.isEmpty || tasks.contains { $0.projectID == nil })
            }
        }
        .onAppear {
            guard !asked else { return }
            asked = true
            mac.taskSplit = nil
            mac.ask(.splitTasks(message: message))
        }
        .onChange(of: mac.taskSplit) { _, result in
            if let result, result.message == message { tasks = result.tasks }
        }
    }
}

/// Linear tickets: pick some, let the Mac match them to projects, start.
struct TicketsScreen: View {
    let mac: MacState
    let done: () -> Void
    @Environment(\.companionPalette) private var palette
    @State private var picked: Set<String> = []
    @State private var matching = false
    @State private var query = ""

    var body: some View {
        List {
            if matching, let match = mac.ticketMatch {
                ForEach(match.tickets) { ticket in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(ticket.issue.identifier) \(ticket.issue.title)").font(.subheadline.weight(.semibold))
                        Text(match.projects.first { $0.id == ticket.projectID }?.name ?? "No project").font(.caption).foregroundStyle(palette.inkMuted)
                        Text(ticket.branch).font(.caption.monospaced()).foregroundStyle(palette.inkMuted)
                    }
                }
            } else if let list = mac.tickets {
                if let problem = list.problem { Text(problem).foregroundStyle(DK.error) }
                ForEach(list.issues.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.identifier.localizedCaseInsensitiveContains(query) },
                        id: \.identifier) { issue in
                    Button {
                        if picked.contains(issue.identifier) { picked.remove(issue.identifier) } else { picked.insert(issue.identifier) }
                    } label: {
                        HStack {
                            Image(systemName: picked.contains(issue.identifier) ? "checkmark.circle.fill" : "circle").foregroundStyle(palette.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(issue.title).foregroundStyle(palette.ink)
                                Text("\(issue.identifier) · \(issue.state)").font(.caption).foregroundStyle(palette.inkMuted)
                            }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .searchable(text: $query)
        .navigationTitle("Pick Up Tickets")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if matching, let match = mac.ticketMatch {
                    Button("Start \(match.tickets.count)") {
                        mac.perform(.startTickets(match.tickets))
                        done()
                    }
                } else {
                    Button("Next") {
                        matching = true
                        mac.ticketMatch = nil
                        mac.ask(.matchTickets(Array(picked)))
                    }
                    .disabled(picked.isEmpty)
                }
            }
        }
        .onAppear { mac.ask(.linearTickets()) }
    }
}
