import BenchKit
import SwiftUI

/// The agent's checklist above the message box, as on the Mac. Folded,
/// it's one line: how long the turn has run, the current step, and steps
/// done over a progress bar. Tap to open the list.
struct ChecklistBar: View {
    let items: [ChecklistItem]
    let session: CompanionSession
    /// Subagents at work, counted on the folded line since this bar takes
    /// the agents bar's place.
    var agents: [AgentStatus]?
    @AppStorage("next.checklistExpanded") private var expanded = false
    @Environment(\.companionPalette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            if expanded {
                ScrollView {
                    ChecklistRows(items: items, textSize: 15, spacing: 9, wraps: true, usesPalette: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                        .padding(.bottom, 10)
                }
                .frame(maxHeight: 240)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
                Rectangle().fill(palette.hairline).frame(height: 1)
            }
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                VStack(spacing: 7) {
                    HStack(spacing: 8) {
                        ActivityMark(activity: session.activity, size: 12)
                        if let since = session.since {
                            ActiveTimer(since: since, activity: session.activity)
                        }
                        Text(items.current?.label ?? "Every step done")
                            .foregroundStyle(palette.ink.opacity(0.85))
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        if let running = agents?.filter(\.isRunning).count, running > 0 {
                            Label("\(running)", systemImage: "person.2")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkMuted)
                                .accessibilityLabel(running == 1 ? "1 agent working" : "\(running) agents working")
                        }
                        Text("\(items.doneCount)/\(items.count)")
                            .monospacedDigit()
                            .foregroundStyle(palette.inkMuted)
                            .contentTransition(.numericText())
                        Image(systemName: "chevron.up")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .font(.footnote)
                    ChecklistProgressBar(progress: items.progress, track: palette.hairline)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Checklist, \(items.doneCount) of \(items.count) steps done")
            .accessibilityHint(expanded ? "Hides the checklist" : "Shows every step")
        }
        .dockBar()
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.7), trigger: items.doneCount) { old, new in new > old }
    }
}

/// The agent's subagents above the message box, as on the Mac. Folded,
/// it's one line: how many are working and what one is doing. Tap to see
/// each.
struct AgentsBar: View {
    let agents: [AgentStatus]
    @AppStorage("next.agentsExpanded") private var expanded = false
    @Environment(\.companionPalette) private var palette

    var body: some View {
        let running = agents.filter(\.isRunning)
        VStack(spacing: 0) {
            if expanded {
                ScrollView {
                    AgentStatusRows(agents: agents, textSize: 15, spacing: 10, usesPalette: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                        .padding(.bottom, 10)
                }
                .frame(maxHeight: 240)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
                Rectangle().fill(palette.hairline).frame(height: 1)
            }
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    if running.isEmpty {
                        Image(systemName: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(palette.done)
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                    Text(running.isEmpty ? (agents.count == 1 ? "Agent done" : "\(agents.count) agents done")
                         : running.count == 1 ? "1 agent" : "\(running.count) agents")
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.ink)
                        .fixedSize()
                        .contentTransition(.numericText())
                    if let action = running.first?.action {
                        Text(action)
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.up")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .font(.footnote)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(running.isEmpty ? "Agents done" : running.count == 1 ? "1 agent working" : "\(running.count) agents working")
            .accessibilityHint(expanded ? "Hides the agents" : "Shows each agent")
        }
        .dockBar()
        .animation(.snappy(duration: 0.25), value: agents)
    }
}

extension View {
    /// The plate a bar above the message box sits on, the box's own shape.
    func dockBar() -> some View { modifier(DockBar()) }
}

private struct DockBar: ViewModifier {
    @Environment(\.companionPalette) private var palette
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: SessionScreen.dockRadius, style: .continuous)
        content
            .clipShape(shape)
            .cardPlate(SessionScreen.dockRadius)
            .overlay(shape.strokeBorder(palette.hairline))
    }
}
