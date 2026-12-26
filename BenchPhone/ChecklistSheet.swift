import BenchKit
import SwiftUI

/// Only the summary lives in the chat. The list can grow without moving
/// the editor or its controls, including when a new step arrives mid-reply.
struct ChecklistBar: View {
    let items: [ChecklistItem]
    let session: CompanionSession
    var compact: Bool
    let open: () -> Void

    private var tint: Color { PhoneTheme.color(for: session.activity) ?? PhoneTheme.hairline }

    var body: some View {
        Button(action: open) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    ActivityMark(activity: session.activity, size: 13)
                    if compact {
                        Text("\(items.doneCount)/\(items.count)")
                            .font(.subheadline.monospacedDigit().weight(.medium))
                            .fixedSize()
                    } else if let since = session.since {
                        ActiveTimer(since: since, activity: session.activity)
                    }
                    Text(items.current?.label ?? "Every step done")
                        .foregroundStyle(PhoneTheme.ink.opacity(0.85))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !compact, let running = session.pinnedAgents?.filter(\.isRunning).count, running > 0 {
                        Label("\(running)", benchSymbol: "person.2")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(PhoneTheme.inkMuted)
                    }
                    Image(benchSymbol: "chevron.up")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PhoneTheme.inkMuted)
                }
                .font(.subheadline)
                if !compact { ChecklistStepsBar(items: items, activity: session.activity) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, compact ? 0 : 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(PhoneTheme.surface, in: RoundedRectangle(cornerRadius: PhoneTheme.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: PhoneTheme.Radius.card).strokeBorder(tint.opacity(0.45)))
        .accessibilityLabel("Checklist, \(items.doneCount) of \(items.count) steps done")
        .accessibilityValue(items.current?.label ?? "Every step done")
        .accessibilityHint("Shows every step")
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.7), trigger: items.doneCount) { old, new in new > old }
    }
}

struct ChecklistSheet: View {
    let items: [ChecklistItem]
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 17

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        // One row per ID. The shared grouped view normally
                        // omits older completed steps in a long checklist.
                        ForEach(items) { item in
                            ChecklistRows(items: [item], textSize: textSize, usesPalette: true)
                                .fixedSize(horizontal: false, vertical: true)
                                .id(item.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                }
                .onAppear {
                    // Only on entry. Live updates shouldn't pull the list
                    // away from a step the reader scrolled to.
                    if let current = items.current { proxy.scrollTo(current.id, anchor: .center) }
                }
            }
            .background(PhoneTheme.canvas)
            .navigationTitle("Checklist · \(items.doneCount)/\(items.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }
}
