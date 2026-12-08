import AppKit
import BenchKit
import SwiftUI

/// Starts a Claude agent on its own branch: makes a git worktree for the
/// project, then opens a Claude tab there with your first prompt.
struct NewAgentSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(TerminalManager.self) private var terminals
    @Environment(\.dismiss) private var dismiss
    /// The repo the agent works in: the one the sheet was opened from,
    /// until you pick another in the Repo row.
    @State private var parent: Project

    @State private var prompt = ""
    /// The name you typed, or the one an issue or ticket brought. Empty is
    /// "Auto": the agent names the branch from the prompt.
    @State private var branch = ""
    /// True while the field holds a name you typed. Emptying it goes back
    /// to a name that's picked for you.
    @State private var branchEdited = false
    @State private var base = ""
    @State private var branches: [String] = []
    /// Branch names already in the repo, so a suggested name skips them.
    @State private var taken: Set<String> = []
    /// The name an agent gave the branch, and the prompt it was for. Not
    /// shown: it's asked for ahead of time so starting doesn't wait on it.
    @State private var named: (prompt: String, branch: String)?
    /// Waits for the typing to stop, then asks an agent for a name.
    @State private var naming: Task<Void, Never>?
    @State private var isCreating = false
    @State private var error: String?
    /// Setup for the new worktree, saved on the project for next time.
    @State private var setupFiles = ""
    @State private var setupCommand = ""
    @State private var showsSetup = false
    /// The repo's open GitHub issues. None until `gh` answers, and none
    /// for a repo that isn't on GitHub.
    @State private var issues: [GitHubIssue] = []
    /// The issue this agent starts from, which wrote the prompt and branch.
    @State private var issue: GitHubIssue?
    @State private var showsIssues = false
    /// Your Linear tickets, when Linear is connected in Settings.
    @State private var tickets: [LinearIssue] = []
    @State private var ticketsLoading = true
    @State private var ticketsProblem: String?
    /// The Linear ticket this agent starts from. It or an issue, not both.
    @State private var ticket: LinearIssue?
    @State private var showsTickets = false
    /// Which agent does the work, when there's more than one to choose.
    @State private var agent = Agents.standard.id
    /// Pictures that go with the prompt: chosen, pasted or dropped here.
    @State private var attachments: [RemoteAttachment]
    @State private var dropTargeted = false
    @State private var pasteMonitor: Any?
    @FocusState private var promptFocused: Bool
    @Environment(ProjectIcons.self) private var icons

    /// The words and pictures are only passed in to draw the sheet filled in.
    /// An `issue` opens the sheet already started from it, as picking it
    /// from the list here would.
    init(parent: Project, prompt: String = "", attachments: [RemoteAttachment] = [], issue: GitHubIssue? = nil) {
        _parent = State(initialValue: parent)
        _prompt = State(initialValue: issue?.prompt ?? prompt)
        _branch = State(initialValue: issue?.branch ?? "")
        _attachments = State(initialValue: attachments)
        _issue = State(initialValue: issue)
    }

    private var agentName: String { Agents.provider(agent)?.name ?? Agents.standard.name }

    private var typedBranch: String { branch.trimmingCharacters(in: .whitespaces) }

    /// The branch as far as it's known before starting: what's in the
    /// field, or with that emptied the ticket's or issue's own. Nil is
    /// "Auto".
    private var knownBranch: String? {
        typedBranch.nilIfEmpty ?? ticket?.branchName ?? issue.map { BranchNames.unused($0.branch, taken: taken) }
    }

    /// With nothing to name the branch from, there's nothing to start.
    private var canStart: Bool {
        !isCreating && (knownBranch != nil || !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    /// Where the agent's copy of the repo will be: its folder, or the one
    /// that folder goes in while the branch has no name yet.
    private var worktreeFolder: URL {
        if let knownBranch { return Worktrees.folder(forRepo: parent.url, branch: knownBranch) }
        return Worktrees.folder(forRepo: parent.url, branch: "branch").deletingLastPathComponent()
    }

    private static let hairline = Color.primary.opacity(0.09)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                ProjectIcon(project: parent, image: icons.image(for: parent), size: 36)
                    .accessibilityHidden(true)
                SheetHeader(title: "New Agent in \(parent.name)",
                            detail: "\(agentName) works in its own copy of the repo on a new branch, so it won't touch your checkout or other agents.")
            }

            composer

            VStack(alignment: .leading, spacing: 6) {
                details
                if let ticket, !LinearTask.branchKeepsLink(knownBranch ?? "", to: ticket) {
                    Text(LinearTask.unlinkedWarning(for: ticket))
                        .font(.ui(size: 11))
                        .foregroundStyle(ActivityBackground.waiting)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                        .transition(.opacity)
                }
            }

            if let error {
                Text(error)
                    .font(.ui(size: 12))
                    .foregroundStyle(Theme.Status.failed)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }

            HStack(spacing: 8) {
                Label(worktreeFolder.path.abbreviatingWithTilde, benchSymbol: "folder")
                    .labelStyle(.titleAndIcon)
                    .font(.ui(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(knownBranch == nil ? "The agent works in a new folder in here" : "The folder the agent works in")
                Spacer(minLength: 12)
                Button("Cancel") { dismiss() }
                    .buttonStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                // The button you pressed says what it's doing: it stays put,
                // turns off, and its label rolls over to the work in progress,
                // growing to fit. One label, not two swapped in and out: the
                // button's plate is drawn around each view in its label, so
                // two crossfading labels would draw two buttons.
                Button(action: create) {
                    HStack(spacing: 6) {
                        if isCreating {
                            LayerMotion(kind: .arc(NSColor(Theme.onAccent), lineWidth: 1.6))
                                .frame(width: 10, height: 10)
                                .transition(.opacity.combined(with: .scale(scale: 0.5)))
                        }
                        Text(isCreating ? "Creating worktree…" : "Start Agent")
                            .contentTransition(.opacity)
                    }
                }
                .buttonStyle(.prominent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canStart)
            }
            .animation(Theme.Motion.state, value: isCreating)
        }
        // A problem or a warning makes room for itself and fades in.
        .animation(Theme.Motion.state, value: error)
        .animation(Theme.Motion.state, value: ticket.map { !LinearTask.branchKeepsLink(knownBranch ?? "", to: $0) } ?? false)
        .sheetFrame(.regular)
        // Over everything, so a picture dropped on the prompt is attached
        // and its path isn't typed in.
        .overlay {
            ImageDropCatcher(canDrop: !isCreating, targeted: { dropTargeted = $0 }) { pasteboard in
                attachments += RemoteAttachment.pasted(from: pasteboard, numberedFrom: attachments.count + 1)
            }
        }
        .onChange(of: prompt) { _, text in nameBranch(from: text) }
        .onChange(of: agent) { _, _ in
            named = nil
            nameBranch(from: prompt, wait: .zero)
        }
        .onDisappear { naming?.cancel() }
        .onAppear(perform: watchForPaste)
        .onDisappear(perform: stopWatchingForPaste)
        .task {
            // The repo the sheet opened with; a repo changed while `gh` was
            // asked is left to changeRepo(to:).
            let opened = parent.id
            issues = GitHubIssues.cached(repo: parent.url)
            let loaded = await GitHubIssues.load(repo: parent.url)
            guard parent.id == opened else { return }
            issues = loaded
        }
        .task {
            guard LinearAccount.shared.isConnected else { return }
            tickets = LinearIssues.cached
            switch await LinearIssues.load() {
            case .success(let loaded): tickets = loaded
            case .failure(let failure): ticketsProblem = failure.message
            }
            ticketsLoading = false
        }
        .task {
            promptFocused = true
            // Changing the repo below reloads its own answers; this only
            // fills in the one the sheet opened with. A repo changed while
            // git was asked is left to changeRepo(to:), which answers again.
            let opened = parent.id
            setupFiles = (parent.setupFiles ?? Worktrees.suggestedSetupFiles(repo: parent.url)).joined(separator: ", ")
            setupCommand = parent.setupCommand ?? ""
            let git = GitClient(root: parent.url)
            let list = await git.branches()
            guard parent.id == opened else { return }
            branches = list
            taken = await Worktrees.takenBranches(repo: parent.url)
            guard parent.id == opened else { return }
            if !branchEdited, ticket == nil, !branch.isEmpty { branch = BranchNames.unused(branch, taken: taken) }
            // A prompt the sheet opened with is named straight away.
            if named == nil, naming == nil { nameBranch(from: prompt, wait: .zero) }
            let preferred = await AgentLauncher.preferredBase(repo: parent.url) ?? ""
            guard parent.id == opened else { return }
            base = preferred
            if !base.isEmpty, !branches.contains(base) { branches.insert(base, at: 0) }
        }
    }

    // MARK: The prompt

    /// One box for everything the agent is told: the words, the pictures
    /// that go with them, and along the bottom where it starts from and
    /// who does the work.
    private var composer: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            TextEditor(text: $prompt)
                .font(.ui(size: 13))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 7)
                .padding(.top, 9)
                .frame(height: 112)
                .overlay(alignment: .topLeading) {
                    if prompt.isEmpty {
                        Text("What should \(agentName) work on?")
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
                .accessibilityLabel("What should \(agentName) work on?")

            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachments) { attachment in
                            PictureThumbnail(attachment: attachment) {
                                attachments.removeAll { $0.id == attachment.id }
                            }
                            .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                    }
                    // Room for the remove buttons, which sit over the corners.
                    .padding(.top, 6)
                    .padding(.trailing, 6)
                    .padding(.horizontal, 12)
                }
                .scrollClipDisabled()
                .padding(.top, 4)
                .transition(.opacity)
            }

            HStack(spacing: 14) {
                Button(action: attach) {
                    BenchIcon("paperclip")
                        .font(.ui(size: 13))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .playsIcons()
                .foregroundStyle(.secondary)
                .help("Attach pictures. You can also paste them, or drop them here.")
                .accessibilityLabel("Attach Pictures")
                issueControl
                Spacer(minLength: 8)
                agentControl
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .animation(Theme.Motion.state, value: issues.isEmpty)
            .animation(Theme.Motion.state, value: issue)
            .animation(Theme.Motion.state, value: ticket)
        }
        .background(TerminalTheme.shared.sheetField, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(dropTargeted ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(promptFocused ? 0.3 : 0.12)),
                                    lineWidth: dropTargeted ? 2 : 1))
        .animation(Theme.Motion.hover, value: promptFocused)
        .animation(Theme.Motion.hover, value: dropTargeted)
        .animation(Theme.Motion.state, value: attachments.map(\.id))
    }

    /// Who does the work, when there's more than one agent to choose.
    @ViewBuilder
    private var agentControl: some View {
        if Agents.offered.count > 1 {
            Menu {
                Picker("Agent", selection: $agent) {
                    ForEach(Agents.offered, id: \.id) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 4) {
                    Text(agentName)
                    Image(benchSymbol: "chevron.up.chevron.down")
                        .font(.ui(size: 8, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .font(.ui(size: 12))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose the agent that does the work")
            .accessibilityLabel("Agent")
        }
    }

    private func attach() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        guard panel.runModal() == .OK else { return }
        attachments += panel.urls.compactMap { url in
            (try? Data(contentsOf: url)).map { RemoteAttachment(name: url.lastPathComponent, data: $0) }
        }
    }

    /// Command-V anywhere in the sheet attaches a copied picture, and
    /// leaves text to the fields.
    private func watchForPaste() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.window?.isSheet == true,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v",
                  !isCreating else { return event }
            let pasted = RemoteAttachment.pasted(from: .general, numberedFrom: attachments.count + 1)
            guard !pasted.isEmpty else { return event }
            attachments += pasted
            return nil
        }
    }

    private func stopWatchingForPaste() {
        if let pasteMonitor { NSEvent.removeMonitor(pasteMonitor) }
        pasteMonitor = nil
    }

    // MARK: Branch and setup

    /// Where the work happens, as one card of rows: the new branch, the
    /// branch it starts from, and what to set up in the new worktree.
    private var details: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return VStack(spacing: 0) {
            row("Branch", symbol: "arrow.triangle.branch") {
                TextField("Branch", text: Binding(
                    get: { branch },
                    set: {
                        // The field can hand back what it already holds.
                        guard $0 != branch else { return }
                        branch = $0
                        branchEdited = !$0.trimmingCharacters(in: .whitespaces).isEmpty
                        if branchEdited { naming?.cancel() } else { nameBranch(from: prompt) }
                    }
                ), prompt: branchPlaceholder)
                .textFieldStyle(.plain)
                .font(.ui(size: 12, design: .monospaced))
                .help("Auto names the branch from your prompt when the agent starts. Type a name to use your own.")
                .accessibilityLabel("Branch")
            }
            Self.hairline.frame(height: 1)
            row("Repo", symbol: "externaldrive") {
                Menu {
                    Picker("Repo", selection: Binding(
                        get: { parent.id },
                        set: { if let picked = store.project($0) { changeRepo(to: picked) } }
                    )) {
                        // Real repos only: a worktree is a branch of one.
                        ForEach(store.projects.filter { !$0.isWorktree }, id: \.id) { project in
                            Text(project.name).tag(project.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    HStack(spacing: 5) {
                        ProjectIcon(project: parent, image: icons.image(for: parent), size: 14)
                        Text(parent.name)
                            .font(.ui(size: 12))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.ui(size: 8, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("The repo the agent works in")
                .accessibilityLabel("Repo")
                Spacer(minLength: 0)
            }
            Self.hairline.frame(height: 1)
            row("Starts from", symbol: "arrow.turn.down.right") {
                Menu {
                    Picker("Starts from", selection: $base) {
                        ForEach(branches, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    HStack(spacing: 5) {
                        Text(base.isEmpty ? "Default branch" : base)
                            .font(.ui(size: 12, design: .monospaced))
                            .lineLimit(1)
                        Image(benchSymbol: "chevron.up.chevron.down")
                            .font(.ui(size: 8, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(branches.isEmpty)
                .help("The branch the new one starts from")
                .accessibilityLabel("Starts from")
                Spacer(minLength: 0)
            }
            Self.hairline.frame(height: 1)
            Button {
                withAnimation(.snappy(duration: 0.2)) { showsSetup.toggle() }
            } label: {
                row("Setup", symbol: "shippingbox") {
                    Text(setupSummary.isEmpty ? "Nothing to copy or run" : setupSummary)
                        .font(.ui(size: 12))
                        .foregroundStyle(setupSummary.isEmpty ? .tertiary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .opacity(showsSetup ? 0 : 1)
                    Spacer(minLength: 8)
                    Image(benchSymbol: "chevron.right")
                        .font(.ui(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(showsSetup ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Setup")
            .accessibilityValue(showsSetup ? "Expanded" : setupSummary)
            Fold(isOpen: showsSetup) {
                VStack(alignment: .leading, spacing: 0) {
                    row("Copy files", symbol: nil, height: 28) {
                        TextField("Copy files", text: $setupFiles, prompt: Text(".env, .env.local").foregroundStyle(.tertiary))
                            .textFieldStyle(.plain)
                            .font(.ui(size: 12, design: .monospaced))
                            .accessibilityLabel("Copy files")
                    }
                    row("Then run", symbol: nil, height: 28) {
                        TextField("Then run", text: $setupCommand,
                                  prompt: Text(PackageManager.detect(in: parent.url)?.installCommand ?? "npm install").foregroundStyle(.tertiary))
                            .textFieldStyle(.plain)
                            .font(.ui(size: 12, design: .monospaced))
                            .accessibilityLabel("Then run")
                    }
                    Text("Files are copied from \(parent.name) since git doesn't track them. The command runs in a shell tab. Both are remembered for this project.")
                        .font(.ui(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, Self.rowInset)
                        .padding(.trailing, 12)
                        .padding(.top, 4)
                        .padding(.bottom, 12)
                }
            }
        }
        .background(Color.primary.opacity(0.04), in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Self.hairline))
    }

    /// What an empty branch field will use: the ticket's or issue's name,
    /// or "Auto", in the plain font so it doesn't read as a branch.
    private var branchPlaceholder: Text {
        if let knownBranch { return Text(verbatim: knownBranch).foregroundStyle(.tertiary) }
        return Text("Auto").font(.ui(size: 12)).foregroundStyle(.secondary)
    }

    /// Where a row's value starts: past its symbol and its label.
    private static let rowInset: CGFloat = 12 + 16 + 8 + 76 + 8

    /// A row of the card: a small symbol, what the row is, and its value.
    private func row<Value: View>(_ label: String, symbol: String?, height: CGFloat = 34, @ViewBuilder value: () -> Value) -> some View {
        HStack(spacing: 8) {
            Group {
                if let symbol {
                    Image(benchSymbol: symbol)
                        .font(.ui(size: 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                } else {
                    Color.clear
                }
            }
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
            Text(label)
                .font(.ui(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 76, alignment: .leading)
            value()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: height)
    }

    /// Under the prompt: a way to start from one of the repo's open
    /// issues, or the issue that was picked. It sits on the line the
    /// paperclip is on, so the sheet doesn't jump when the issues arrive.
    @ViewBuilder
    private var issueControl: some View {
        if let ticket {
            HStack(spacing: 4) {
                Button { showsTickets = true } label: {
                    Label {
                        Text(verbatim: ticket.identifier)
                    } icon: {
                        Image(benchSymbol: "ticket")
                    }
                }
                .help(ticket.title)
                Button(action: clearTicket) {
                    Image(benchSymbol: "xmark")
                        .font(.ui(size: 9, weight: .semibold))
                        .padding(3)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(.secondary)
                .help("Don't start from this ticket")
                .accessibilityLabel("Remove Ticket")
            }
            .buttonStyle(.plain)
            .font(.ui(size: 12, weight: .medium))
            .foregroundStyle(Theme.accent)
            .popover(isPresented: $showsTickets, arrowEdge: .bottom) { ticketPicker }
            .transition(.opacity)
        } else {
            if issue == nil, LinearAccount.shared.isConnected {
                Button { showsTickets = true } label: {
                    Label("From Linear", benchSymbol: "ticket")
                }
                .buttonStyle(.plain)
                .font(.ui(size: 12))
                .foregroundStyle(.secondary)
                .help("Start from one of the Linear tickets assigned to you")
                .popover(isPresented: $showsTickets, arrowEdge: .bottom) { ticketPicker }
                .transition(.opacity)
            }
            githubControl
        }
    }

    private var ticketPicker: some View {
        LinearPicker(issues: tickets, isLoading: ticketsLoading, problem: ticketsProblem, selected: ticket, pick: pick)
    }

    @ViewBuilder
    private var githubControl: some View {
        if let issue {
            HStack(spacing: 4) {
                Button { showsIssues = true } label: {
                    Label {
                        // Verbatim, or the number gets a thousands separator.
                        Text(verbatim: "Issue #\(issue.number)")
                    } icon: {
                        Image(benchSymbol: "smallcircle.filled.circle")
                    }
                }
                .help(issue.title)
                Button(action: clearIssue) {
                    Image(benchSymbol: "xmark")
                        .font(.ui(size: 9, weight: .semibold))
                        .padding(3)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(.secondary)
                .help("Don't start from this issue")
                .accessibilityLabel("Remove Issue")
            }
            .buttonStyle(.plain)
            .font(.ui(size: 12, weight: .medium))
            .foregroundStyle(Theme.accent)
            .popover(isPresented: $showsIssues, arrowEdge: .bottom) { issuePicker }
            .transition(.opacity)
        } else if !issues.isEmpty {
            Button { showsIssues = true } label: {
                Label("From Issue", benchSymbol: "smallcircle.filled.circle")
            }
            .buttonStyle(.plain)
            .font(.ui(size: 12))
            .foregroundStyle(.secondary)
            .help("Start from one of this repo's open GitHub issues")
            .popover(isPresented: $showsIssues, arrowEdge: .bottom) { issuePicker }
            .transition(.opacity)
        }
    }

    private var issuePicker: some View {
        IssuePicker(issues: issues, selected: issue, pick: pick)
    }

    /// Whatever was typed besides the picked issue's own prompt.
    private var ownWords: String {
        var text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if let issue, text.hasPrefix(issue.prompt) { text = String(text.dropFirst(issue.prompt.count)) }
        if let ticket {
            let written = LinearTask.prompt(for: ticket)
            if text.hasPrefix(written) { text = String(text.dropFirst(written.count)) }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Starts from an issue: it writes the prompt, above anything already
    /// typed, and names the branch unless you named one.
    private func pick(_ picked: GitHubIssue) {
        let own = ownWords
        issue = picked
        prompt = own.isEmpty ? picked.prompt : picked.prompt + "\n\n" + own
        if !branchEdited { branch = BranchNames.unused(picked.branch, taken: taken) }
        showsIssues = false
        promptFocused = true
    }

    /// Starts from a Linear ticket: the same, with the branch Linear
    /// suggests, which is what ties the work back to the ticket.
    private func pick(_ picked: LinearIssue) {
        let own = ownWords
        issue = nil
        ticket = picked
        prompt = LinearTask.prompt(for: picked, adding: own)
        if !branchEdited { branch = picked.branchName }
        showsTickets = false
        promptFocused = true
    }

    private func clearTicket() {
        let own = ownWords
        ticket = nil
        prompt = own
        if !branchEdited { branch = "" }
    }

    private func clearIssue() {
        let own = ownWords
        issue = nil
        prompt = own
        if !branchEdited { branch = "" }
    }

    /// Asks an agent for a name that says what the work is, once the
    /// typing has stopped for `wait`, unless you named the branch or an
    /// issue did. The name is kept for when the agent starts.
    private func nameBranch(from text: String, wait: Duration = .seconds(1)) {
        guard !branchEdited, issue == nil, ticket == nil else { return }
        naming?.cancel()
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard BranchNames.isWorthAsking(text) else {
            named = nil
            return
        }
        guard named?.prompt != text else { return }
        let agent = agent
        naming = Task {
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            let name = await BranchNamer.name(for: text, agent: agent)
            guard !Task.isCancelled, let name else { return }
            named = (text, name)
        }
    }

    /// Works in another repo: everything that repo answers is asked again
    /// below, and the branch starts over, named from the prompt or ticket.
    private func changeRepo(to picked: Project) {
        guard picked.id != parent.id else { return }
        let own = ownWords
        parent = picked
        branchEdited = false
        // A GitHub issue belongs to the repo, so it starts over. A Linear
        // ticket goes with the account, so it stays and keeps its branch.
        issue = nil
        if let ticket {
            branch = ticket.branchName
        } else {
            prompt = own
            branch = ""
        }
        setupFiles = (picked.setupFiles ?? Worktrees.suggestedSetupFiles(repo: picked.url)).joined(separator: ", ")
        setupCommand = picked.setupCommand ?? ""
        issues = []
        base = ""
        branches = []
        Task {
            let git = GitClient(root: picked.url)
            let list = await git.branches()
            guard parent.id == picked.id else { return }
            branches = list
            taken = await Worktrees.takenBranches(repo: picked.url)
            guard parent.id == picked.id else { return }
            if !branchEdited, ticket == nil, !branch.isEmpty { branch = BranchNames.unused(branch, taken: taken) }
            let preferred = await AgentLauncher.preferredBase(repo: picked.url) ?? ""
            guard parent.id == picked.id else { return }
            base = preferred
            if !base.isEmpty, !branches.contains(base) { branches.insert(base, at: 0) }
        }
        Task {
            let cached = GitHubIssues.cached(repo: picked.url)
            let loaded = await GitHubIssues.load(repo: picked.url)
            guard parent.id == picked.id else { return }
            issues = cached
            issues = loaded
        }
    }

    private var fileList: [String] {
        setupFiles.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// "Copies .env, runs npm install", shown while Setup is collapsed.
    private var setupSummary: String {
        var parts: [String] = []
        if !fileList.isEmpty { parts.append("copies " + fileList.joined(separator: ", ")) }
        let command = setupCommand.trimmingCharacters(in: .whitespaces)
        if !command.isEmpty { parts.append("runs " + command) }
        guard let first = parts.first else { return "" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
    }

    private func create() {
        // Command-Return still reaches the button while it works.
        guard canStart else { return }
        let known = knownBranch
        let files = fileList
        let command = setupCommand.trimmingCharacters(in: .whitespaces)
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = base.isEmpty ? nil : base
        let fromIssue = issue != nil
        let issue = issue
        let ticket = ticket
        let pictures = attachments.map(\.data)
        // A suggested name is checked again, in case a branch or folder
        // turned up since. One you typed, or Linear's, is used as is.
        let suggested = !branchEdited && ticket == nil
        let named = named
        let agent = agent
        naming?.cancel()
        isCreating = true
        error = nil
        Task {
            do {
                var branch: String
                if let known {
                    branch = known
                } else if let named, named.prompt == prompt {
                    branch = named.branch
                } else {
                    // Started before an agent had named the branch for these
                    // words: it gets a few seconds to, as the first words
                    // make a poor name.
                    branch = await BranchNamer.name(for: prompt, agent: agent, timeout: 6)
                        ?? named?.branch ?? Worktrees.suggestBranch(from: prompt)
                }
                if suggested { branch = await Worktrees.unusedBranch(branch, repo: parent.url) }
                if let ticket {
                    // The ticket is read again in full, with its comments
                    // and pictures, and saved for the agent.
                    let prepared = try await LinearAgent.prepare(ticket.identifier)
                    try await LinearAgent.start(prepared, parent: parent, branch: branch, base: base, prompt: prompt, files: files,
                                                command: command, select: true, savesSetup: true, store: store, terminals: terminals,
                                                agent: agent, pictures: pictures)
                } else {
                    let id = try await AgentLauncher.start(parent: parent, branch: branch, base: base, prompt: prompt, files: files,
                                                           command: command, store: store, terminals: terminals, agent: agent, pictures: pictures)
                    // So the repo's GitHub page knows an agent has it.
                    if let issue { store.setGitHub(GitHubLink(kind: .issue, number: issue.number, url: issue.url, title: issue.title), for: id) }
                }
                Analytics.capture(.agentStarted, ["kind": "single", "count": 1, "from_phone": false, "from_issue": fromIssue,
                                                  "from_linear": ticket != nil, "pictures": pictures.count])
                dismiss()
            } catch {
                self.error = error.localizedDescription
                isCreating = false
            }
        }
    }
}

/// A picture going with the prompt: a small preview, with a button on its
/// corner to take it off. Hover for its name.
private struct PictureThumbnail: View {
    let attachment: RemoteAttachment
    let remove: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
        Group {
            if let thumbnail = attachment.thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(benchSymbol: "photo")
                    .font(.ui(size: 16))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(0.06))
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.14)))
        .overlay(alignment: .topTrailing) {
            Button(action: remove) {
                Image(benchSymbol: "xmark")
                    .font(.ui(size: 8, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 18, height: 18)
                    .background(TerminalTheme.shared.sheetBackground, in: Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.18)))
                    .contentShape(Circle())
            }
            .buttonStyle(.pressable)
            .offset(x: 6, y: -6)
            .help("Remove this picture")
            .accessibilityLabel("Remove \(attachment.name)")
        }
        .help(attachment.name)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(attachment.name)
    }
}

extension String {
    /// "/Users/matt/Apps" as "~/Apps".
    var abbreviatingWithTilde: String { (self as NSString).abbreviatingWithTildeInPath }
}
