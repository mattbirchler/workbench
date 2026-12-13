import AVFoundation
import BenchKit
import PhotosUI
import Speech
import SwiftUI

/// The message box, laid out like the Mac's: one rounded box with what the
/// agent is doing along its top, the text, and a row of controls under it
/// (attach, commands, hold to talk, the permission mode, the model, how
/// full the context is, and send). A draft that starts with `!` is a shell
/// command and one that starts with `/btw` a side question; a chip stands
/// for either. Drafts are kept per session until sent.
struct Composer: View {
    let mac: MacState
    let session: CompanionSession
    let project: CompanionProject
    @Bindable var box: ComposerModel
    @Environment(\.companionPalette) private var palette
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// What the field holds: the draft without the `!` or `/btw` that the
    /// chip stands for. Its own state, kept in step with the draft both
    /// ways, because a field only takes a change made from here once what
    /// you typed has landed in what it's bound to.
    @State private var field = ""
    /// Where the cursor is, so Shift-Return can put a new line there.
    @State private var selection: TextSelection?
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showsPhotos = false
    @State private var importing = false
    @State private var dictation = Dictation()
    @FocusState private var focused: Bool
    @State private var saveTask: Task<Void, Never>?
    /// Set by the model list to switch models or effort.
    @State private var modelRequest: ModelRequest?
    /// The model being switched to, until the Mac reports it.
    @State private var switchingModel: ModelChoice?
    @State private var showsModels = false
    /// The effort level shown in the list, and whether you changed it.
    @State private var pickerEffort: EffortLevel?
    @State private var effortChanged = false
    /// The files and folders `@` can name, worked out once per listing.
    @State private var mentionList: [FileMention] = []
    /// What was sent last, to drop dictation's echo of it.
    @State private var lastSent: (text: String, at: Date)?

    struct Attachment: Identifiable {
        let id = UUID()
        var name: String
        var data: Data
        var preview: UIImage?
    }

    static let maxAttachments = 4

    var body: some View {
        VStack(spacing: 8) {
            if let suggestion = session.suggestion, canType, box.draft.isEmpty, box.attachments.isEmpty {
                // The agent's guess at what you'll say next.
                SuggestedReply(suggestion: suggestion, agentName: session.agentTitle) {
                    box.draft = suggestion
                    focused = true
                    Haptics.tap()
                }
                .transition(.opacity)
            }
            lists
            messageBox
        }
        .animation(.snappy, value: session.suggestion)
        .animation(.snappy, value: box.draft.isEmpty)
        .animation(.snappy, value: mode)
        .animation(.snappy, value: showsModels)
        .animation(.snappy, value: box.attachments.map(\.id))
        .animation(.snappy, value: ComposerStatus.shows(for: session))
        .modelSwitching($modelRequest, switching: $switchingModel, model: session.model,
                        switchModel: { run($0.command) }, setEffort: { run($0.command) })
        .onAppear(perform: load)
        .onChange(of: field) { _, text in fieldChanged(to: text) }
        .onChange(of: box.draft, initial: true) { old, new in draftChanged(from: old, to: new) }
        .onChange(of: box.focusRequests) { _, _ in focused = true }
        .onChange(of: mac.files[project.id]?.paths, initial: true) { _, paths in
            mentionList = FileMention.all(from: paths ?? [])
        }
        .onChange(of: showsModels) { _, shows in
            guard shows else { return }
            pickerEffort = session.effortLevel
            effortChanged = false
            focused = false
        }
        .onChange(of: dictation.text) { _, said in
            guard !said.isEmpty else { return }
            box.draft = dictation.prefix + said
        }
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            photoItems = []
            Task { await addPhotos(items) }
        }
        .photosPicker(isPresented: $showsPhotos, selection: $photoItems,
                      maxSelectionCount: max(1, Self.maxAttachments - box.attachments.count), matching: .images)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls.prefix(Self.maxAttachments - box.attachments.count) {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url), data.count < 20 << 20 {
                    box.attachments.append(Attachment(name: url.lastPathComponent, data: data, preview: UIImage(data: data)))
                }
            }
        }
        .onDrop(of: [.image], isTargeted: nil) { providers in
            for provider in providers.prefix(Self.maxAttachments - box.attachments.count) {
                _ = provider.loadDataRepresentation(for: .image) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in
                        if let resized = await Self.resized(data), box.attachments.count < Self.maxAttachments {
                            box.attachments.append(resized)
                        }
                    }
                }
            }
            return true
        }
        // Command-period stops the agent, with a hardware keyboard.
        .background {
            Button("Stop \(session.agentTitle)", action: stop)
                .keyboardShortcut(".", modifiers: .command)
                .disabled(session.activity != .working)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    // MARK: The box

    private var messageBox: some View {
        let shape = RoundedRectangle(cornerRadius: SessionScreen.dockRadius, style: .continuous)
        let stopAction: (() -> Void)? = session.activity == .working ? { stop() } : nil
        let noteSymbol = mode == .shell ? "terminal" : "arrow.turn.down.right"
        let noteTint: Color = mode == .shell ? shellTint : palette.accent
        return VStack(alignment: .leading, spacing: 8) {
            if ComposerStatus.shows(for: session) {
                ComposerStatus(session: session, stop: stopAction)
                    .transition(.opacity)
            }
            if !box.attachments.isEmpty { attachmentStrip }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                chip
                textField
            }
            .padding(.trailing, 4)
            if let note = modeNote {
                Label(note, systemImage: noteSymbol)
                    .font(.caption)
                    .foregroundStyle(noteTint)
                    .lineLimit(2)
                    .transition(.opacity)
            }
            controls
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .cardPlate(SessionScreen.dockRadius)
        .overlay(shape.strokeBorder(borderColor))
        .animation(.easeOut(duration: 0.15), value: focused)
    }

    private var borderColor: Color {
        switch mode {
        case .shell: shellTint.opacity(0.55)
        case .sideQuestion: palette.accent.opacity(0.55)
        case .message: focused ? palette.ink.opacity(0.18) : palette.hairline
        }
    }

    /// Stands for the `!` or `/btw` you typed, so there's no space to think
    /// about after it. Tap it to go back to a message, keeping your words.
    @ViewBuilder
    private var chip: some View {
        switch mode {
        case .shell:
            Button { box.draft = ShellDraft.leaving(box.draft) } label: {
                Text("!")
                    .font(.body.monospaced().weight(.bold))
                    .foregroundStyle(shellTint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(shellTint.opacity(0.2)))
                    .fingerSized()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shell command")
            .accessibilityHint("Goes back to a message for \(session.agentTitle), keeping what you typed")
            .transition(.opacity.combined(with: .scale(scale: 0.8)))
        case .sideQuestion:
            Button { box.draft = ComposerDraft.leaving(box.draft) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "bubble.left.and.text.bubble.right")
                        .font(.footnote.weight(.semibold))
                    Text("btw")
                        .font(.body.weight(.semibold))
                }
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.accent.opacity(0.18)))
                .fingerSized()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Side question")
            .accessibilityHint("Goes back to a message for \(session.agentTitle), keeping what you typed")
            .transition(.opacity.combined(with: .scale(scale: 0.8)))
        case .message:
            EmptyView()
        }
    }

    private var textField: some View {
        TextField(placeholder, text: $field, selection: $selection, axis: .vertical)
            // An iPad has room for a pasted paragraph or two; an iPhone
            // keeps it short, above the keyboard.
            .lineLimit(1...(sizeClass == .regular ? 14 : 6))
            .textFieldStyle(.plain)
            .font(mode == .shell ? .body.monospaced() : .body)
            .foregroundStyle(palette.ink)
            .tint(mode == .shell ? shellTint : palette.accent)
            // A command is typed as it is: no capital letter to start it,
            // no corrected words.
            .textInputAutocapitalization(mode == .shell ? .never : .sentences)
            .autocorrectionDisabled(mode == .shell)
            .focused($focused)
            .disabled(!canType)
            .frame(minHeight: 28)
            // With a hardware keyboard, Return sends and Shift-Return (or
            // Option-Return) starts a new line, as on the Mac. The field
            // ends editing on any hardware Return even when it's handled
            // here, so the line goes in from here and the field is focused
            // again. The on-screen keyboard is unchanged.
            .onKeyPress(.return, phases: .down) { press in
                if press.modifiers.contains(.shift) || press.modifiers.contains(.option) {
                    insertNewline()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { focused = true }
                } else if canSend {
                    submit()
                }
                return .handled
            }
            // Also with a hardware keyboard: Escape, or Delete in the empty
            // box, leaves shell mode or a side question.
            .onKeyPress(keys: [.escape, .delete], phases: .down) { press in
                guard mode != .message, press.key == .escape || ComposerDraft.isEmpty(box.draft) else { return .ignored }
                box.draft = ComposerDraft.leaving(box.draft)
                return .handled
            }
    }

    /// The row under the text, in the Mac's order.
    private var controls: some View {
        HStack(spacing: 0) {
            Menu {
                Button { showsPhotos = true } label: { Label("Photos", systemImage: "photo") }
                Button { importing = true } label: { Label("Files", systemImage: "doc") }
            } label: {
                Image(systemName: "paperclip")
                    .font(.body)
                    .foregroundStyle(palette.inkMuted)
                    .fingerSized(width: 36)
            }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .disabled(!canType || box.attachments.count >= Self.maxAttachments)
            .accessibilityLabel("Attach")
            CommandsMenu(session: session, commands: commands.filter { $0.source != .builtIn },
                         run: { run($0.command) }, pick: pick,
                         sideQuestion: {
                             box.draft = ComposerDraft.draft(forQuestion: ComposerDraft.fieldText(for: box.draft))
                             focused = true
                         },
                         shell: {
                             box.draft = ShellDraft.draft(forCommand: ComposerDraft.fieldText(for: box.draft))
                             focused = true
                         },
                         all: {
                             box.draft = "/"
                             focused = true
                         })
                .disabled(!canType)
            TalkButton(dictation: dictation, inRow: true) {
                dictation.prefix = box.draft.isEmpty ? "" : box.draft + " "
            }
            .disabled(!canType)
            // Both pills in full where they fit. On a narrow screen the mode
            // gives up its name first, then the model's name is cut short.
            ViewThatFits(in: .horizontal) {
                pills(compactMode: false, shrinks: false)
                pills(compactMode: true, shrinks: false)
                pills(compactMode: true, shrinks: true)
            }
            if let tokens = session.contextTokens, let window = session.contextWindow, window > 0 {
                ContextRing(tokens: tokens, window: window, size: 14)
                    .padding(.leading, 4)
                    .padding(.trailing, 8)
            }
            sendButton
        }
    }

    private func pills(compactMode: Bool, shrinks: Bool) -> some View {
        HStack(spacing: 0) {
            Spacer(minLength: 4)
            if let permissionMode {
                ModePill(mode: permissionMode, compact: compactMode) { new in
                    mac.perform(.setPermissionMode(sessionID: session.id, mode: new.rawValue))
                }
            }
            if session.model != nil || session.canRunCommand {
                ModelPill(session: session, switching: switchingModel, shrinks: shrinks) {
                    if showsModels { showsModels = false } else { showsModels = true }
                }
            }
        }
    }

    /// One button for sending and stopping: an arrow that sends, and a
    /// square that stops while the agent works and there's nothing to send.
    private var sendButton: some View {
        let symbol = showsStop ? "stop.fill" : mode == .shell ? "return" : "arrow.up"
        let ink: Color = showsStop ? palette.canvas : canSend ? (mode == .shell ? palette.canvas : palette.onAccent) : palette.inkMuted
        let fill: Color = showsStop ? palette.ink : canSend ? (mode == .shell ? shellTint : palette.accent) : palette.raised
        return Button {
            if showsStop { stop() } else { submit() }
        } label: {
            Image(systemName: symbol)
                .font(showsStop ? .caption.weight(.bold) : .subheadline.weight(.bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(ink)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: showsStop ? 11 : 18, style: .continuous).fill(fill))
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(!canSend && !showsStop)
        .keyboardShortcut(.return, modifiers: .command)
        .accessibilityLabel(showsStop ? "Stop \(session.agentTitle)" : mode == .shell ? "Run" : mode == .sideQuestion ? "Ask" : "Send")
        .accessibilityHint(showsStop ? "Interrupts \(session.agentTitle), like pressing Escape in its terminal" : "")
        .animation(.easeOut(duration: 0.15), value: canSend)
        .animation(.snappy(duration: 0.22), value: showsStop)
    }

    // MARK: Lists above the box

    @ViewBuilder
    private var lists: some View {
        if showsModels {
            ModelPicker(catalog: session.agentCatalog, agentName: session.agentTitle, current: session.model,
                        canSwitch: session.canRunCommand, effort: pickerEffort) { choice in
                showsModels = false
                guard !choice.matches(session.model) else { return }
                // A new model brings its own effort level, so one you just
                // picked goes in again after the switch.
                modelRequest = ModelRequest(model: choice, effort: effortChanged ? pickerEffort : nil)
            } pickEffort: { level in
                pickerEffort = level
                effortChanged = true
                modelRequest = ModelRequest(effort: level)
            } close: {
                showsModels = false
            }
        } else if canType, let matches = SlashCommand.matches(for: box.draft, in: commands, limit: 5), !matches.isEmpty {
            CommandSuggestions(commands: matches, pick: pick)
        } else if canType, let token = mentionToken,
                  case let matches = FileMention.matches(query: token.query, in: mentionList, limit: 5), !matches.isEmpty {
            FileSuggestions(mentions: matches) { mention in
                box.draft.replaceSubrange(token.range, with: mention.insertion)
                focused = true
            }
        }
    }

    /// The commands to suggest: the project's, without the ones that open
    /// something only the agent's terminal can show.
    private var commands: [SlashCommand] {
        (mac.slashCommands[project.id] ?? SlashCommand.builtIn).filter { !$0.opensInTerminal }
    }

    private func pick(_ command: SlashCommand) {
        if command.name == "model" {
            openModels()
            return
        }
        box.draft = command.completion
        focused = true
        Haptics.tap()
    }

    /// The `@` word being typed at the end of a message, which the
    /// project's files can finish. Not in a shell command or a side
    /// question, where an `@` is just an `@`.
    private var mentionToken: ComposerToken? {
        guard mode == .message, !mentionList.isEmpty,
              let token = ComposerToken.at(box.draft.utf16.count, in: box.draft), token.kind == .file else { return nil }
        return token
    }

    // MARK: What it's doing

    private var mode: ComposerMode { ComposerDraft.mode(of: box.draft) }

    /// The shell's color: the one the chat gives inline code.
    private var shellTint: Color { palette.code }

    /// The box can be typed in while the session takes messages, and
    /// while the Mac is away: what's sent then goes when it's back.
    private var canType: Bool { session.canReply || !mac.isConnected }

    private var canSend: Bool {
        // A side question is just the question: pictures wait for the next message.
        if mode == .sideQuestion { return canType && !ComposerDraft.isEmpty(box.draft) }
        let hasText = !box.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !ShellDraft.isEmptyCommand(box.draft)
        return canType && (hasText || !box.attachments.isEmpty)
    }

    /// True while the send button is a stop button: the agent is working
    /// and there's nothing to send. Type, and it's an arrow that queues.
    private var showsStop: Bool {
        session.activity == .working && box.draft.isEmpty && box.attachments.isEmpty
    }

    private var permissionMode: PermissionMode? {
        guard session.agentCatalog.has(.permissionModes) else { return nil }
        return session.permissionMode.flatMap(PermissionMode.init(rawValue:))
    }

    private var placeholder: String {
        switch mode {
        case .shell: return "Command to run"
        case .sideQuestion: return "Ask a side question"
        case .message: break
        }
        if !mac.isConnected { return "Message (sends when \(mac.name) is back)" }
        guard session.canReply else {
            return session.isStarting ? "Starting \(session.agentTitle)" : (session.replyProblem ?? "Can't send right now")
        }
        return session.activity == .working ? "Queue a message for when \(session.agentTitle) finishes this step" : "Message \(session.agentTitle)"
    }

    private var modeNote: String? {
        switch mode {
        case .shell: "Runs in the shell on the Mac. \(session.agentTitle) sees what it prints."
        case .sideQuestion: "\(session.agentTitle) answers on the side. It isn't added to the conversation."
        case .message: nil
        }
    }

    // MARK: Attachments

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(box.attachments) { attachment in
                    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                    Group {
                        if let preview = attachment.preview {
                            Image(uiImage: preview).resizable().scaledToFill()
                        } else {
                            VStack(spacing: 4) {
                                Image(systemName: "doc").font(.title3)
                                Text(attachment.name).font(.caption2).lineLimit(2)
                            }
                            .padding(6)
                            .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .frame(width: 56, height: 56)
                    .background(palette.raised)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(palette.hairline))
                    .overlay(alignment: .topTrailing) {
                        Button {
                            box.attachments.removeAll { $0.id == attachment.id }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(palette.ink)
                                .frame(width: 20, height: 20)
                                .background(palette.surface, in: Circle())
                                .overlay(Circle().strokeBorder(palette.hairline))
                                // A bigger target than the mark itself.
                                .padding(8)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: 14, y: -14)
                        .accessibilityLabel("Remove \(attachment.name)")
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            // Room for the remove buttons, which sit over the corners.
            .padding(.top, 6)
            .padding(.trailing, 8)
        }
        .scrollClipDisabled()
    }

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard box.attachments.count < Self.maxAttachments, let data = try? await item.loadTransferable(type: Data.self) else { continue }
            if let resized = await Self.resized(data), box.attachments.count < Self.maxAttachments { box.attachments.append(resized) }
        }
    }

    /// A picture at most 2,048 points on its long side, as JPEG, made off
    /// the main thread.
    nonisolated static func resized(_ data: Data) async -> Attachment? {
        await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: data) else { return nil }
            let longest = max(image.size.width, image.size.height)
            let scale = min(1, 2048 / max(longest, 1))
            let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return nil }
            let preview = resized.preparingThumbnail(of: CGSize(width: 160, height: 160))
            return Attachment(name: "Photo-\(UUID().uuidString.prefix(6)).jpg", data: jpeg, preview: preview)
        }.value
    }

    // MARK: Sending

    /// Sends, unless the message is just `/model`: that opens the list of
    /// models instead, as it does in Claude Code's terminal.
    private func submit() {
        if ModelChoice.opensPicker(box.draft), box.attachments.isEmpty {
            openModels()
        } else {
            send()
        }
    }

    /// Opens the model list for a `/model` typed in the box, which it
    /// takes out. The model pill opens it and leaves your message alone.
    private func openModels() {
        box.draft = ""
        showsModels = true
    }

    private func send() {
        guard canSend else { return }
        // A `!` with no command after it isn't a message.
        let text = ShellDraft.isEmptyCommand(box.draft) ? "" : box.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let question = SideQuestion.question(in: text) {
            // The agent answers /btw in a pop-up only its terminal shows,
            // so the Mac asks it separately, and pictures stay for the
            // next message.
            guard !question.isEmpty else { return }
            let asked = SideQuestion(question: question)
            if mac.isConnected { mac.sideQuestions[session.id] = asked }
            mac.perform(.askSideQuestion(sessionID: session.id, id: asked.id, question: question))
        } else if box.attachments.isEmpty {
            mac.perform(.reply(sessionID: session.id, text: text), chat: session.id, text: text)
        } else {
            let files = box.attachments.map { CompanionAttachment(name: $0.name, data: $0.data) }
            mac.perform(.replyWithAttachments(sessionID: session.id, text: text, attachments: files), chat: session.id,
                        text: text.isEmpty ? "\(files.count) attached" : text)
            box.attachments = []
        }
        lastSent = (text, .now)
        box.draft = ""
        dictation.prefix = ""
        saveTask?.cancel()
        mac.database.save(draft: "", for: session.id)
        // Usually it's one message, then reading the reply: give the
        // conversation the whole screen.
        focused = false
        Haptics.tap()
    }

    /// Types a command into the agent: a quick command, a model, an effort level.
    private func run(_ command: String) {
        mac.perform(.reply(sessionID: session.id, text: command), chat: session.id, text: command)
        Haptics.tap()
    }

    private func stop() {
        guard session.activity == .working else { return }
        mac.perform(.interrupt(sessionID: session.id))
        Haptics.tap()
    }

    // MARK: The draft

    private func load() {
        if box.draft.isEmpty, let draft = mac.database.draft(for: session.id) { box.draft = draft }
        if mac.slashCommands[project.id] == nil { mac.ask(.slashCommands(projectID: project.id)) }
        askForFiles(box.draft)
        if box.focusOnAppear {
            box.focusOnAppear = false
            // Once the field is on screen: a moment later.
            Task { focused = true }
        }
    }

    /// The project's files, once an `@` has asked for them.
    private func askForFiles(_ draft: String) {
        if draft.contains("@"), mac.files[project.id] == nil { mac.ask(.watchFiles(projectID: project.id)) }
    }

    /// Works the draft out from what was typed, then takes the `!` (and a
    /// space typed after it out of habit) back out of the field.
    private func fieldChanged(to text: String) {
        let edited = ComposerDraft.draft(afterEditing: text, in: mode)
        if text != ComposerDraft.fieldText(for: box.draft), edited != box.draft { box.draft = edited }
        // On the next pass: set in the same one as the typing, the field
        // keeps what was typed.
        DispatchQueue.main.async {
            let shown = ComposerDraft.fieldText(for: box.draft)
            if shown != field { field = shown }
        }
    }

    /// The draft changed: typed, sent, put back, restored.
    private func draftChanged(from old: String, to draft: String) {
        let shown = ComposerDraft.fieldText(for: draft)
        if shown != field { field = shown }
        guard old != draft else { return }
        saveDraftSoon()
        askForFiles(draft)
        // Typing again puts the model list away.
        if showsModels, !draft.isEmpty { showsModels = false }
        clearDictationEcho(draft, was: old)
        continueList(draft, was: old)
    }

    /// A new line typed at the end of a list item brings the next item's
    /// marker with it; one on an empty item ends the list. Only at the
    /// end, where the cursor goes when the text is set from here.
    private func continueList(_ text: String, was old: String) {
        guard text.hasSuffix("\n"), text.dropLast() == old else { return }
        let edit = ListShorthand.newline(in: old, replacing: old.endIndex..<old.endIndex)
        let continued = ListShorthand.apply(edit, to: old).text
        if continued != text { box.draft = continued }
    }

    /// Clears the field again when the keyboard's dictation puts back what
    /// you just sent. It lands all at once in the empty field, unlike typing.
    private func clearDictationEcho(_ text: String, was old: String) {
        guard let sent = lastSent, Date.now.timeIntervalSince(sent.at) < 3, old.isEmpty else { return }
        let echo = Self.letters(text), original = Self.letters(sent.text)
        guard echo.count >= 2, echo.count * 2 >= original.count,
              original.hasPrefix(echo) || echo.hasPrefix(original) else { return }
        lastSent = nil
        DispatchQueue.main.async { box.draft = "" }
    }

    /// Text without spacing, punctuation or case, since dictation's final
    /// pass can tidy those.
    private static func letters(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
    }

    /// Puts a line break in place of what's selected, or at the cursor,
    /// and leaves the cursor after it. With no cursor known, it goes at
    /// the end.
    private func insertNewline() {
        var text = field
        var range = text.endIndex..<text.endIndex
        if case .selection(let selected)? = selection?.indices,
           selected.lowerBound >= text.startIndex, selected.upperBound <= text.endIndex {
            range = selected
        }
        let offset = text.distance(from: text.startIndex, to: range.lowerBound)
        text.replaceSubrange(range, with: "\n")
        field = text
        selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: offset + 1))
    }

    private func saveDraftSoon() {
        saveTask?.cancel()
        let text = box.draft, id = session.id, database = mac.database
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            database.save(draft: text, for: id)
        }
    }
}

/// Hold to talk: listens while held, on this device, and puts the words in
/// the message box to check before sending.
struct TalkButton: View {
    let dictation: Dictation
    /// Drawn bare, to sit in the message box's row of controls.
    var inRow = false
    let willStart: () -> Void
    @Environment(\.companionPalette) private var palette
    @GestureState private var holding = false

    var body: some View {
        Image(systemName: dictation.isListening ? "waveform" : "mic.fill")
            .symbolEffect(.variableColor.iterative, isActive: dictation.isListening)
            .font(.body)
            .frame(width: 36, height: 36)
            .foregroundStyle(dictation.isListening ? palette.onAccent : inRow ? palette.inkMuted : palette.ink)
            .background(dictation.isListening ? palette.accent : inRow ? .clear : palette.raised, in: Circle())
            .contentShape(Circle())
            .scaleEffect(holding ? 1.15 : 1)
            .animation(.snappy, value: holding)
            .gesture(
                LongPressGesture(minimumDuration: 0.15)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .updating($holding) { value, state, _ in
                        if case .second(true, _) = value { state = true }
                    }
                    .onChanged { value in
                        if case .second(true, _) = value, !dictation.isListening {
                            willStart()
                            Haptics.tap()
                            dictation.start()
                        }
                    }
                    .onEnded { _ in dictation.stop() }
            )
            .accessibilityLabel("Hold to talk")
            .accessibilityAction(named: dictation.isListening ? "Stop listening" : "Start listening") {
                if dictation.isListening { dictation.stop() } else { willStart(); dictation.start() }
            }
            .alert("Can't listen", isPresented: Binding(get: { dictation.problem != nil }, set: { if !$0 { dictation.problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(dictation.problem ?? "")
            }
    }
}

@MainActor
@Observable
final class Dictation {
    private(set) var isListening = false
    private(set) var text = ""
    var prefix = ""
    var problem: String?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?

    /// True from the press until the finger lifts. Asking for permission
    /// takes a while the first time, and by then the hold may be over.
    @ObservationIgnored private var isHeld = false

    func start() {
        guard !isListening, !isHeld else { return }
        isHeld = true
        problem = nil
        Task {
            guard await Self.speechAllowed(), await AVAudioApplication.requestRecordPermission() else {
                isHeld = false
                problem = "Allow the microphone and speech recognition for Workbench in Settings, then try again."
                return
            }
            if isHeld { begin() }
        }
    }

    private func begin() {
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            isHeld = false
            problem = "Speech recognition isn't available right now."
            return
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // On this device only: what you say never leaves the phone.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.addsPunctuation = true
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // No microphone to hear (a call in progress, a simulator without
        // one): a tap with an empty format raises an exception.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            problem = "The microphone isn't available right now."
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        Self.tap(input, format: format, into: request)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            problem = "The microphone isn't available right now."
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        self.engine = engine
        self.request = request
        text = ""
        isListening = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let said = result?.bestTranscription.formattedString
            let finished = result?.isFinal == true || error != nil
            Task { @MainActor in
                guard let self else { return }
                if let said { self.text = said }
                if finished { self.finish() }
            }
        }
    }

    // The system calls these two back on its own threads. They're kept
    // off the main actor, since a closure made on it checks that it's
    // called there and stops the app when it isn't.

    private nonisolated static func speechAllowed() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    private nonisolated static func tap(_ input: AVAudioInputNode, format: AVAudioFormat, into request: SFSpeechAudioBufferRecognitionRequest) {
        nonisolated(unsafe) let request = request
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
            request.append(buffer)
        }
    }

    func stop() {
        isHeld = false
        request?.endAudio()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        isListening = false
    }

    private func finish() {
        stop()
        task = nil
        request = nil
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
