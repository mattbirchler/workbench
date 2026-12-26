import BenchKit
import SwiftUI

/// The Mac's automations: what each does and when, how its last run went,
/// a switch to pause it, and a way to run it now. Making and editing them
/// happens on the Mac.
struct AutomationsScreen: View {
    @Environment(CompanionClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    /// The automation just asked to run, until the Mac's list shows it.
    @State private var started: UUID?

    /// The ended automation being turned back on, while it asks for how long.
    @State private var restarting: Automation?

    private var list: AutomationList { client.automations ?? AutomationList(automations: [], runs: []) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let problem = client.lastProblem {
                        Text(problem)
                            .font(.footnote)
                            .foregroundStyle(PhoneTheme.error)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if list.automations.isEmpty {
                        empty
                    } else {
                        ForEach(list.automations) { row($0) }
                        Text("Workbench doesn't wake a sleeping Mac. A time it sleeps through runs once when it wakes.")
                            .font(.footnote)
                            .foregroundStyle(PhoneTheme.inkMuted)
                            .padding(.top, 4)
                    }
                }
                .padding(16)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .background(PhoneTheme.canvas)
            .navigationTitle("Automations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onChange(of: client.automations) { _, _ in started = nil }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(benchSymbol: "clock")
                .font(.title)
                .foregroundStyle(PhoneTheme.inkMuted)
                .accessibilityHidden(true)
            Text("No Automations Yet")
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(PhoneTheme.ink)
            Text("Make one in Workbench on your Mac, on the Automations page, and it shows up here.")
                .font(.subheadline)
                .foregroundStyle(PhoneTheme.inkMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .padding(.horizontal, 24)
    }

    private func row(_ automation: Automation) -> some View {
        let run = list.runs(of: automation.id).first
        let project = client.snapshot?.projects.first { $0.id == automation.projectID }?.name ?? "Project removed"
        let isRunning = run?.state == .running || started == automation.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(automation.name)
                        .font(.system(.callout, design: .rounded, weight: .semibold))
                        .foregroundStyle(PhoneTheme.ink)
                    Text(([project, automation.schedule.summary()] + [modelSummary(of: automation)].compactMap { $0 }).joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(PhoneTheme.inkMuted)
                }
                Spacer(minLength: 8)
                Toggle("Runs on schedule", isOn: Binding(get: { !automation.isPaused },
                                                         set: { turn($0, automation) }))
                    .labelsHidden()
                    .tint(PhoneTheme.accent)
                    .accessibilityLabel("\(automation.name) runs on schedule")
                    .confirmationDialog("Turn “\(automation.name)” back on?",
                                        isPresented: Binding(get: { restarting?.id == automation.id }, set: { if !$0 { restarting = nil } }),
                                        titleVisibility: .visible) {
                        Button("For Another Week") { restart(automation, for: .weekOfYear) }
                        Button("For Another Month") { restart(automation, for: .month) }
                        Button("With No End Date") { restart(automation, for: nil) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Its end date has passed. You can pick an exact date in Workbench on your Mac.")
                    }
            }
            if let run {
                Text("\(AutomationWording.when(run.started).capitalizedFirst). \(AutomationWording.outcome(of: run))")
                    .font(.subheadline)
                    .foregroundStyle(color(of: run))
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(AutomationWording.next(for: automation, hasRun: run != nil))
                    .font(.footnote)
                    .foregroundStyle(automation.pausedReason == nil ? PhoneTheme.inkMuted : PhoneTheme.error)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(isRunning ? "Running" : "Run Now") {
                    started = automation.id
                    client.runAutomation(automation.id)
                }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(PhoneTheme.ink)
                .disabled(isRunning || client.status != .connected)
            }
        }
        .padding(14)
        .background(PhoneTheme.surface, in: RoundedRectangle(cornerRadius: PhoneTheme.Radius.card, style: .continuous))
        .opacity(automation.isPaused ? 0.75 : 1)
    }

    /// "Opus, High" for an automation given a model or an effort, named
    /// as its agent on the Mac names them.
    private func modelSummary(of automation: Automation) -> String? {
        let agents = client.snapshot?.agents ?? []
        let agent = automation.agent.flatMap { id in agents.first { $0.id == id } } ?? agents.first
        return automation.modelSummary(models: agent?.catalog?.models ?? [])
    }

    /// The switch. One that ended needs to know how long to run for now.
    private func turn(_ on: Bool, _ automation: Automation) {
        if on, automation.hasEnded() {
            restarting = automation
        } else {
            client.setAutomationPaused(!on, id: automation.id)
        }
    }

    private func restart(_ automation: Automation, for span: Calendar.Component?) {
        var automation = automation
        automation.lastDay = span.flatMap { Calendar.current.date(byAdding: $0, value: 1, to: .now) }.map { CalendarDay($0) }
        automation.setPaused(false)
        client.saveAutomation(automation)
    }

    private func color(of run: AutomationRun) -> Color {
        switch run.state {
        case .running: run.needsYou ? PhoneTheme.waiting : PhoneTheme.working
        case .failed: PhoneTheme.error
        case .finished, .skipped: PhoneTheme.ink
        }
    }
}

private extension String {
    /// "today at 7:00" as "Today at 7:00", for the start of a line.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
