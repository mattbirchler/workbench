import BenchKit
import SwiftUI

/// A Mac's plan limits as one row of small rings on a plate, the way they
/// sit at the foot of the Mac's sidebar. Everything stays grey while it's
/// fine and colors in as it gets used up. A tap opens the details.
/// Draws nothing until the Mac has sent its limits.
struct UsageMeters: View {
    let mac: MacState
    @Environment(\.companionPalette) private var palette
    @State private var showsSheet = false

    var body: some View {
        if let usage = mac.planUsage, !usage.limits.isEmpty {
            Button { showsSheet = true } label: {
                // Countdowns tick by the minute; a reset can come at any time.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(usage.limits) { limit in
                            meter(limit, now: context.date)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 10)
                .plate(over: palette.surface, ink: palette.ink, hairline: palette.hairline,
                       in: RoundedRectangle(cornerRadius: 14, style: .continuous), level: .card)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .contain)
            .accessibilityHint("Shows your plan's limits")
            .sheet(isPresented: $showsSheet) { PlanUsageSheet(mac: mac) }
        }
    }

    private func meter(_ limit: PlanLimit, now: Date) -> some View {
        let calm = palette.ink.opacity(0.35)
        let percent = limit.percent(at: now)
        // Without a budget there's no share to fill: the ring stays grey
        // and the caption says how much instead.
        let unbudgeted = limit.isSpend && limit.budget == nil
        let caption = limit.isSpend
            ? PlanLimit.shortDollars(limit.resetsAt.map { $0 <= now } == true ? 0 : limit.dollars ?? 0)
            : limit.shortName
        return VStack(spacing: 3) {
            UsageRing(percent: percent, elapsed: unbudgeted ? nil : limit.elapsed(at: now),
                      tint: unbudgeted ? calm : UsageColor.quiet(for: limit, at: now, calm: calm),
                      size: 22, lineWidth: 3, showsPercent: false,
                      label: limit.name, value: UsageRing.spokenValue(limit, now: now))
            Text(caption)
                .font(.caption2.weight(.medium))
                .foregroundStyle(palette.inkMuted)
                .lineLimit(1)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Every plan limit by name: how much is used, how that compares with the
/// time gone (the tick on the ring), and when it resets.
struct PlanUsageSheet: View {
    let mac: MacState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionPalette) private var palette

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                ScrollView {
                    VStack(spacing: 10) {
                        if let usage = mac.planUsage, !usage.limits.isEmpty {
                            ForEach(usage.limits) { row($0, now: context.date) }
                            Text("The tick on each ring is how far through its window you are. Ahead of the tick, you're using it faster than it refills.")
                                .font(.footnote)
                                .foregroundStyle(palette.inkMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                                .padding(.top, 4)
                        } else {
                            Text("\(mac.name) hasn't sent its plan's limits yet.")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                        }
                        if let usage = mac.usage {
                            NavigationLink {
                                UsageScreen(mac: mac)
                            } label: {
                                HStack {
                                    Label("Usage and Costs", systemImage: "chart.bar.xaxis")
                                    Spacer()
                                    Text(UsageText.money(usage.cost(lastDays: 30)))
                                        .foregroundStyle(palette.inkMuted)
                                        .monospacedDigit()
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(palette.inkMuted.opacity(0.7))
                                }
                                .font(.subheadline)
                                .foregroundStyle(palette.ink)
                                .padding(14)
                                .overviewPanel()
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 8)
                        }
                    }
                    .padding(16)
                }
            }
            .background(palette.canvas)
            .navigationTitle("Plan Usage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func row(_ limit: PlanLimit, now: Date) -> some View {
        HStack(spacing: 14) {
            UsageRing(limit: limit, now: now, size: 46, lineWidth: 5, showsPercent: true, showsPace: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(limit.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.ink)
                Text(limit.isSpend ? limit.summary(at: now) : "\(Int(limit.percent(at: now).rounded()))% used")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer(minLength: 8)
            if let left = limit.timeLeft(at: now) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(left)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(palette.ink)
                    Text("to reset")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overviewPanel()
        .accessibilityElement(children: .combine)
    }
}
