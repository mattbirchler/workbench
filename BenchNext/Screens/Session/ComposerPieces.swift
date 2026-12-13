import BenchKit
import SwiftUI

/// What the message box holds, kept by the screen so the conversation can
/// hand text back to it: a queued message to edit, a reply that didn't go.
@MainActor
@Observable
final class ComposerModel {
    /// The whole message, with its `! ` or `/btw ` when it has one.
    var draft = ""
    var attachments: [Composer.Attachment] = []
    /// Counts requests to put the cursor in the box.
    var focusRequests = 0
    /// Set to put the cursor in the box when it next comes on screen.
    var focusOnAppear = false

    /// Puts text back in the box, under anything already typed there.
    func putBack(_ text: String) {
        draft = draft.isEmpty ? text : draft + "\n" + text
        focusRequests += 1
    }
}

extension View {
    /// Room for a finger around a control drawn at the Mac's size.
    func fingerSized(width: CGFloat? = nil) -> some View {
        frame(minWidth: width, minHeight: 36).contentShape(Rectangle())
    }
}

// MARK: Status

/// What the agent is doing right now, along the top of the message box:
/// working on something or waiting on you, for how long, and how to stop
/// it. The Mac's `ComposerStatus`.
struct ComposerStatus: View {
    let session: CompanionSession
    /// Nil when there's nothing to stop.
    let stop: (() -> Void)?
    @Environment(\.companionPalette) private var palette

    /// True while there's something to say.
    static func shows(for session: CompanionSession) -> Bool {
        [.working, .remoteWorking, .waiting].contains(session.activity)
    }

    var body: some View {
        HStack(spacing: 10) {
            StateDot(activity: session.activity, size: 8)
                .padding(.leading, 4)
            Text(text)
                .foregroundStyle(palette.ink(for: session.activity))
                .lineLimit(1)
                .contentTransition(.opacity)
            if let since = session.since {
                ActiveTimer(since: since, activity: session.activity)
                    .fontWeight(.regular)
                    .opacity(0.75)
            }
            Spacer(minLength: 8)
            if let stop, session.activity == .working {
                Button(action: stop) {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(palette.inkMuted.opacity(0.45)))
                        .fingerSized()
                }
                .buttonStyle(.pressable)
                .foregroundStyle(palette.inkMuted)
                .accessibilityLabel("Stop \(session.agentTitle)")
                .accessibilityHint("Interrupts \(session.agentTitle), like pressing Escape in its terminal")
            }
        }
        .font(.footnote)
        .frame(minHeight: 24)
        .animation(.easeInOut(duration: 0.2), value: text)
    }

    private var text: String {
        switch session.activity {
        case .waiting:
            if session.isAllowOrDeny || session.questions != nil { return "Waiting for you" }
            return session.question ?? "Waiting for you"
        case .remoteWorking:
            return (session.actionText ?? "Working") + (session.remoteHost.map { " on \($0)" } ?? "")
        default:
            return session.actionText ?? "Working"
        }
    }
}

/// The agent's guess at what you'll say next: tap to put it in the box.
struct SuggestedReply: View {
    let suggestion: String
    let agentName: String
    let use: () -> Void
    @Environment(\.companionPalette) private var palette

    var body: some View {
        Button(action: use) {
            Label(suggestion, systemImage: "arrow.turn.down.right")
                .font(.subheadline)
                .foregroundStyle(palette.ink)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(palette.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.hairline))
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHint("Puts \(agentName)'s suggested message in the message box")
    }
}

// MARK: Pills

/// How much the agent does before asking, beside the model. A menu
/// switches it, the way Shift-Tab does in its terminal. The pill shows the
/// mode it's switching to until the Mac reports it. Bypass is drawn as a
/// warning, and asks for Face ID first when actions are guarded.
struct ModePill: View {
    let mode: PermissionMode
    /// Only its symbol, where there's no room for its name.
    var compact = false
    let set: (PermissionMode) -> Void
    @Environment(\.companionPalette) private var palette
    @Environment(AppLock.self) private var lock
    @State private var switching: PermissionMode?

    private var shown: PermissionMode { switching ?? mode }

    var body: some View {
        Menu {
            Picker("Mode", selection: Binding(get: { shown }, set: choose)) {
                ForEach(PermissionMode.offered, id: \.self) { option in
                    // Two lines of text: the name, and what it does under it.
                    Label {
                        Text(option.name)
                        Text(option.detail)
                    } icon: {
                        Image(systemName: option.symbol)
                    }
                    .tag(option)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: shown.symbol)
                    .font(.caption2.weight(.semibold))
                if !compact {
                    Text(shown.name)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
                if switching != nil {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
            }
            .foregroundStyle(shown == .bypass ? DK.error : palette.inkMuted)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(shown == .bypass ? DK.error.opacity(0.14) : .clear, in: Capsule())
            .overlay { if shown == .bypass { Capsule().strokeBorder(DK.error.opacity(0.4), lineWidth: 0.5) } }
            .fixedSize()
            .fingerSized()
            .animation(.easeInOut(duration: 0.15), value: shown)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: shown)
        .onChange(of: mode) { _, new in
            if new == switching { switching = nil }
        }
        .accessibilityLabel("Mode \(shown.name)")
        .accessibilityValue(shown.detail)
        .accessibilityHint("Chooses how much the agent does before asking")
    }

    private func choose(_ option: PermissionMode) {
        guard option != mode else { switching = nil; return }
        Task {
            if option == .bypass, !(await lock.confirm("Turn on bypass mode")) { return }
            switching = option
            set(option)
            // Give up on showing it if the Mac never reports it.
            try? await Task.sleep(for: .seconds(4))
            if switching == option { switching = nil }
        }
    }
}

/// The model the agent is using. Tap it for the same list `/model` opens.
/// Shows the model picked right away, with a spinner until it's confirmed.
struct ModelPill: View {
    let session: CompanionSession
    /// The model being switched to, until the Mac reports it.
    let switching: ModelChoice?
    /// Lets the name be cut short when there's no room for all of it.
    var shrinks = false
    let open: () -> Void
    @Environment(\.companionPalette) private var palette

    private var current: String? { switching?.name ?? session.model }
    /// Fable gets an amber capsule all the time, so it's never missed.
    private var costly: Bool { ModelChoice.usesLimitsFaster(model: session.model, switching: switching) }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 4) {
                if costly {
                    Image(systemName: "flame.fill")
                        .font(.caption2.weight(.semibold))
                }
                Text(ModelChoice.label(model: session.model, switching: switching))
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                if switching != nil {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
            }
            .foregroundStyle(costly ? ModelChoice.costlyColor : palette.inkMuted)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(costly ? ModelChoice.costlyColor.opacity(0.14) : .clear, in: Capsule())
            .overlay { if costly { Capsule().strokeBorder(ModelChoice.costlyColor.opacity(0.35), lineWidth: 0.5) } }
            .fixedSize(horizontal: !shrinks, vertical: true)
            .fingerSized()
            .animation(.easeInOut(duration: 0.15), value: current)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Model \(current ?? "unknown")")
        .accessibilityValue(costly ? ModelChoice.usesLimitsFasterNote : "")
        .accessibilityHint("Shows the models and effort levels")
    }
}

// MARK: Lists above the box

private extension View {
    /// The plate the lists above the message box sit on.
    func composerList() -> some View { modifier(ComposerListPlate()) }
}

private struct ComposerListPlate: ViewModifier {
    @Environment(\.companionPalette) private var palette
    func body(content: Content) -> some View {
        content
            .padding(.vertical, 4)
            .cardPlate(DK.Radius.card)
            .overlay(RoundedRectangle(cornerRadius: DK.Radius.card, style: .continuous).strokeBorder(palette.hairline))
            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
    }
}

/// The models to switch to, above the message box, like the list Claude
/// Code shows in its terminal. Tap one to switch.
struct ModelPicker: View {
    /// What the session's agent offers.
    let catalog: AgentCatalog
    let agentName: String
    /// The session's model, like "Opus 5.5".
    let current: String?
    let canSwitch: Bool
    /// The effort level shown, or nil when the Mac doesn't know it.
    let effort: EffortLevel?
    let pick: (ModelChoice) -> Void
    let pickEffort: (EffortLevel) -> Void
    let close: () -> Void
    @Environment(\.companionPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Switch Model")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    if !canSwitch {
                        Text("You can change the model once \(agentName) finishes")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                Spacer(minLength: 8)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.inkMuted)
                        .fingerSized(width: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            ForEach(catalog.models) { choice in
                let isCurrent = choice.matches(current)
                Divider().overlay(palette.hairline).padding(.leading, 14)
                Button { pick(choice) } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(isCurrent ? current ?? choice.name : choice.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.ink)
                                if choice.isEconomy {
                                    Image(systemName: "leaf.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.done)
                                        .accessibilityHidden(true)
                                }
                            }
                            if !choice.summary.isEmpty {
                                Text(choice.summary)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                            }
                            if choice.usesLimitsFaster {
                                Label(ModelChoice.usesLimitsFasterNote, systemImage: "flame.fill")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(ModelChoice.costlyColor)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        if isCurrent {
                            Image(systemName: "checkmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSwitch)
                .opacity(canSwitch ? 1 : 0.6)
                .accessibilityLabel(isCurrent ? "\(choice.name), current model" : choice.name)
            }
            if !catalog.efforts.isEmpty {
                Divider().overlay(palette.hairline).padding(.leading, 14)
                effortRow
            }
        }
        .composerList()
    }

    /// Effort, as steps to tap. A tap sets it right away.
    private var effortRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(effort == nil ? "Effort (default)" : "Effort")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkMuted)
            HStack(spacing: 4) {
                ForEach(catalog.efforts) { level in
                    let isOn = level == effort
                    Button { pickEffort(level) } label: {
                        Text(level.shortName)
                            .font(.caption.weight(isOn ? .semibold : .regular))
                            .foregroundStyle(isOn ? palette.ink : palette.inkMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(isOn ? palette.accent.opacity(0.2) : palette.ink.opacity(0.06), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(level.name) effort")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
        .disabled(!canSwitch)
        .opacity(canSwitch ? 1 : 0.6)
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }
}

/// Slash commands matching what's typed, above the message box. Tap one
/// to put it in the box.
struct CommandSuggestions: View {
    let commands: [SlashCommand]
    let pick: (SlashCommand) -> Void
    @Environment(\.companionPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                if index > 0 { Divider().overlay(palette.hairline).padding(.leading, 14) }
                Button { pick(command) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("/" + command.name)
                                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                .foregroundStyle(palette.ink)
                                .lineLimit(1)
                            if let hint = command.argumentHint {
                                Text(hint)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                            }
                        }
                        if !command.description.isEmpty {
                            Text(command.description)
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Puts this command in the message box")
            }
        }
        .composerList()
    }
}

/// Files and folders that finish the `@` word being typed. Tap one to put
/// it in the message.
struct FileSuggestions: View {
    let mentions: [FileMention]
    let pick: (FileMention) -> Void
    @Environment(\.companionPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(mentions.enumerated()), id: \.element.id) { index, mention in
                if index > 0 { Divider().overlay(palette.hairline).padding(.leading, 14) }
                Button { pick(mention) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: mention.isDirectory ? "folder" : "doc")
                            .font(.footnote)
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 18)
                        Text(mention.isDirectory ? mention.name + "/" : mention.name)
                            .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)
                        if !mention.folder.isEmpty {
                            Text(mention.folder)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mention.path)
                .accessibilityHint(mention.isDirectory ? "Puts this folder in the message" : "Puts this file in the message")
            }
        }
        .composerList()
    }
}

// MARK: Commands

/// The agent's commands without typing them: the quick ones (compacting,
/// clearing), the project's own, a side question and the shell.
struct CommandsMenu: View {
    let session: CompanionSession
    /// The project's own commands, skills and plugins.
    let commands: [SlashCommand]
    let run: (QuickCommand) -> Void
    let pick: (SlashCommand) -> Void
    let sideQuestion: () -> Void
    let shell: () -> Void
    /// Starts a slash in the box, for the whole list.
    let all: () -> Void
    @Environment(\.companionPalette) private var palette
    @State private var confirming: QuickCommand?

    var body: some View {
        let quick = session.agentCatalog.quickCommands
        Menu {
            if !quick.isEmpty {
                Section(session.canRunCommand ? session.agentTitle : "\(session.agentTitle) (once it finishes)") {
                    QuickCommandButtons(session: session, confirming: $confirming, run: run)
                }
            }
            if !commands.isEmpty {
                Section("Commands") {
                    ForEach(commands.prefix(12)) { command in
                        Button("/" + command.name) { pick(command) }
                    }
                    Button("All Commands", systemImage: "slash.circle", action: all)
                }
            } else {
                Button("All Commands", systemImage: "slash.circle", action: all)
            }
            Section {
                if session.agentCatalog.has(.sideQuestions) {
                    Button("Ask a side question", systemImage: "bubble.left.and.text.bubble.right", action: sideQuestion)
                }
                Button("Run in the shell on your Mac", systemImage: "terminal", action: shell)
            }
        } label: {
            Image(systemName: "slash.circle")
                .font(.body)
                .foregroundStyle(palette.inkMuted)
                .fingerSized(width: 36)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Commands")
        .quickCommandConfirmation($confirming, run: run)
    }
}

/// The quick commands as menu items. One that can't be undone asks first.
struct QuickCommandButtons: View {
    let session: CompanionSession
    @Binding var confirming: QuickCommand?
    let run: (QuickCommand) -> Void

    var body: some View {
        ForEach(session.agentCatalog.quickCommands) { command in
            Button(command.title, systemImage: command.symbol) {
                if command.confirmation != nil { confirming = command } else { run(command) }
            }
            .disabled(!session.canRunCommand)
        }
    }
}

extension View {
    /// Asks before a quick command that can't be undone, like clearing.
    func quickCommandConfirmation(_ confirming: Binding<QuickCommand?>, run: @escaping (QuickCommand) -> Void) -> some View {
        confirmationDialog(confirming.wrappedValue?.confirmation?.title ?? "",
                           isPresented: Binding(get: { confirming.wrappedValue != nil }, set: { if !$0 { confirming.wrappedValue = nil } }),
                           titleVisibility: .visible, presenting: confirming.wrappedValue) { command in
            if let confirmation = command.confirmation {
                Button(confirmation.button, role: .destructive) { run(command) }
            }
        } message: { command in
            Text(command.confirmation?.message ?? "")
        }
    }
}
