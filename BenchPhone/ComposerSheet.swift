import BenchKit
import SwiftUI

/// What the message box's + button opens: pictures to attach, the model,
/// effort and permission mode, and the other things the box can do.
struct ComposerSheet: View {
    enum Action {
        case photos, files, models, commands, shell, sideQuestion
        case effort(EffortLevel)
    }

    let session: CompanionSession
    var switchingModel: ModelChoice?
    var mode: PermissionMode?
    var setMode: ((PermissionMode) -> Void)?
    /// Does what a row asked for. The sheet has closed itself first,
    /// except for effort and the permission mode, which change in place.
    let act: (Action) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var effort: EffortLevel?
    @State private var pickedMode: PermissionMode?

    private var efforts: [EffortLevel] { session.agentCatalog.efforts }
    private var shownMode: PermissionMode? { pickedMode ?? mode }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if session.canReply {
                    HStack(spacing: 12) {
                        tile("photo.on.rectangle", "Photo Library") { close(.photos) }
                        tile("folder", "Choose File") { close(.files) }
                    }
                }
                if session.model != nil || session.canRunCommand || shownMode != nil {
                    card {
                        if session.model != nil || session.canRunCommand {
                            Button { close(.models) } label: {
                                row("cpu", "Model", value: ModelChoice.label(model: session.model, switching: switchingModel), chevron: true)
                            }
                            .disabled(!session.canRunCommand)
                            if !efforts.isEmpty {
                                rule
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Effort")
                                        .font(.body)
                                        .foregroundStyle(PhoneTheme.ink)
                                    Picker("Effort", selection: Binding(get: { effort ?? session.effortLevel ?? efforts[0] }, set: { level in
                                        effort = level
                                        act(.effort(level))
                                    })) {
                                        ForEach(efforts, id: \.self) { Text($0.shortName).tag($0) }
                                    }
                                    .pickerStyle(.segmented)
                                    .disabled(!session.canRunCommand)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            }
                        }
                        if let shownMode, let setMode {
                            if session.model != nil || session.canRunCommand { rule }
                            Menu {
                                Picker("Permissions", selection: Binding(get: { shownMode }, set: { new in
                                    pickedMode = new
                                    setMode(new)
                                })) {
                                    ForEach(PermissionMode.offered, id: \.self) { option in
                                        Label {
                                            Text(option.name)
                                            Text(option.detail)
                                        } icon: {
                                            Image(benchSymbol: option.symbol)
                                        }
                                        .tag(option)
                                    }
                                }
                                .pickerStyle(.inline)
                                .labelsHidden()
                            } label: {
                                row(shownMode.symbol, "Permissions", value: shownMode.name,
                                    valueTint: shownMode == .bypass ? PhoneTheme.error : nil, chevron: true)
                            }
                        }
                    }
                }
                if session.canReply {
                    card {
                        Button { close(.commands) } label: { row(glyph: "/", "Commands") }
                        rule
                        Button { close(.shell) } label: { row(glyph: "!", "Run in the shell on your Mac") }
                        rule
                        Button { close(.sideQuestion) } label: {
                            row(glyph: "?", "Ask a side question", detail: "Stays out of the chat")
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.top, 22)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(PhoneTheme.canvas)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(PhoneTheme.canvas)
        .onChange(of: mode) { pickedMode = nil }
    }

    /// Closes the sheet, then acts: a photo picker can't come up from
    /// under a sheet that's still leaving.
    private func close(_ action: Action) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { act(action) }
    }

    private func tile(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(benchSymbol: symbol)
                    .font(.title3.weight(.medium))
                    .frame(height: 26)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(PhoneTheme.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 88)
            .background(PhoneTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) { content() }
            .background(PhoneTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var rule: some View {
        Rectangle().fill(PhoneTheme.hairline).frame(height: 1).padding(.leading, 16)
    }

    private func row(_ symbol: String? = nil, glyph: String? = nil, _ title: String, detail: String? = nil, value: String? = nil,
                     valueTint: Color? = nil, chevron: Bool = false) -> some View {
        HStack(spacing: 12) {
            if let glyph {
                Text(glyph)
                    .font(.body.monospaced().weight(.bold))
                    .foregroundStyle(PhoneTheme.inkMuted)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(PhoneTheme.ink)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(PhoneTheme.inkMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(valueTint ?? PhoneTheme.inkMuted)
                    .lineLimit(1)
            }
            if chevron {
                Image(benchSymbol: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PhoneTheme.inkMuted)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}
