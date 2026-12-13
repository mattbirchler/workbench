import BenchKit
import Charts
import SwiftUI

/// The Mac's Usage page, on the phone: a month of costs at API prices.
struct UsageScreen: View {
    let mac: MacState
    @Environment(\.companionPalette) private var palette

    var body: some View {
        ScrollView {
            if let usage = mac.usage {
                VStack(spacing: 14) {
                    if usage.paysPerToken == true, let spend = mac.planUsage?.limits.first(where: \.isSpend) {
                        MonthSpendPanel(limit: spend)
                    }
                    HStack(spacing: 10) {
                        UsageTile(title: "Today", cost: usage.cost(lastDays: 1), tokens: usage.tokens(lastDays: 1))
                        UsageTile(title: "7 days", cost: usage.cost(lastDays: 7), tokens: usage.tokens(lastDays: 7))
                        UsageTile(title: "30 days", cost: usage.cost(lastDays: 30), tokens: usage.tokens(lastDays: 30))
                    }
                    UsageChart(usage: usage)
                    models(usage)
                    if usage.cacheSavings > 0 {
                        UsagePanel {
                            HStack(alignment: .firstTextBaseline) {
                                Label("Prompt caching saved", systemImage: "bolt")
                                Spacer()
                                Text(UsageText.money(usage.cacheSavings))
                                    .fontWeight(.semibold)
                                    .monospacedDigit()
                            }
                            .font(.subheadline)
                            .foregroundStyle(palette.ink)
                        }
                    }
                    Text(footnote(usage))
                        .font(.footnote)
                        .foregroundStyle(palette.inkMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .padding(16)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(palette.inkMuted.opacity(0.6))
                    Text("No usage yet")
                        .font(.headline)
                        .foregroundStyle(palette.ink)
                    Text("Workbench on your Mac is still reading Claude Code's logs.")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkMuted)
                        .multilineTextAlignment(.center)
                }
                .padding(32)
                .padding(.top, 60)
                .frame(maxWidth: .infinity)
            }
        }
        .background(palette.canvas.ignoresSafeArea())
        .navigationTitle("Usage and Costs")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func footnote(_ usage: CompanionUsage) -> String {
        let updated = usage.updated.formatted(.relative(presentation: .named))
        if usage.paysPerToken == true {
            let source = usage.provider ?? "an API key"
            return "Your Mac's Claude Code uses \(source), which bills by the token, so these are close to what you paid. Worked out at API prices from Claude Code's logs on your Mac. Updated \(updated)."
        }
        return "Estimates at API prices, from Claude Code's logs on your Mac. A Claude plan costs a flat monthly price instead. Updated \(updated)."
    }

    private func models(_ usage: CompanionUsage) -> some View {
        UsagePanel {
            VStack(alignment: .leading, spacing: 12) {
                Text("By model")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                ForEach(usage.models, id: \.name) { model in
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(UsageText.color(family: model.family))
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.name).foregroundStyle(palette.ink)
                            Text("\(UsageText.tokens(model.tokens)) tokens")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer()
                        Text(UsageText.money(model.cost))
                            .monospacedDigit()
                            .foregroundStyle(palette.ink)
                    }
                    .font(.subheadline)
                }
            }
        }
    }
}

/// A stacked bar per day, colored by model family.
private struct UsageChart: View {
    let usage: CompanionUsage
    @Environment(\.companionPalette) private var palette

    private struct Bar: Identifiable {
        var id: String { day + family }
        var day: String
        var date: Date
        var family: String
        var cost: Double
    }

    private var bars: [Bar] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return usage.days.flatMap { day in
            day.cost.filter { $0.value > 0 }.compactMap { family, cost in
                formatter.date(from: day.day).map { Bar(day: day.day, date: $0, family: family, cost: cost) }
            }
        }
    }

    private var families: [String] {
        let totals = usage.days.reduce(into: [String: Double]()) { result, day in
            for (family, cost) in day.cost { result[family, default: 0] += cost }
        }
        return totals.filter { $0.value > 0 }.sorted { $0.value > $1.value }.map(\.key)
    }

    var body: some View {
        UsagePanel {
            VStack(alignment: .leading, spacing: 10) {
                Text("Last 30 days")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                Chart(bars) { bar in
                    BarMark(x: .value("Day", bar.date, unit: .day), y: .value("Cost", bar.cost))
                        .foregroundStyle(by: .value("Model", bar.family))
                }
                .chartForegroundStyleScale(domain: families, range: families.map(UsageText.color(family:)))
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine().foregroundStyle(palette.hairline)
                        AxisValueLabel {
                            if let cost = value.as(Double.self) {
                                Text(UsageText.money(cost, cents: false)).foregroundStyle(palette.inkMuted)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 190)
            }
        }
    }
}

private struct UsageTile: View {
    let title: String
    let cost: Double
    let tokens: Int
    @Environment(\.companionPalette) private var palette

    var body: some View {
        UsagePanel {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                Text(UsageText.money(cost))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.ink)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text(UsageText.tokens(tokens))
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct UsagePanel<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.companionPalette) private var palette

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .plate(over: palette.surface, ink: palette.ink, hairline: palette.hairline,
                   in: RoundedRectangle(cornerRadius: 14, style: .continuous), level: .card)
    }
}

enum UsageText {
    static func money(_ value: Double, cents: Bool = true) -> String {
        let digits = cents && value < 1000 ? 2 : 0
        return value.formatted(.currency(code: "USD").precision(.fractionLength(digits)))
    }

    /// "1.2M", "340K".
    static func tokens(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName).precision(.significantDigits(2)))
    }

    /// The same colors as the Mac's Usage page, checked for color blindness.
    static func color(family: String) -> Color {
        switch family {
        case "Fable": dynamic(light: 0x2A78D6, dark: 0x3987E5)
        case "Opus": dynamic(light: 0xEB6834, dark: 0xD95926)
        case "Sonnet": dynamic(light: 0x1BAF7A, dark: 0x199E70)
        case "Haiku": dynamic(light: 0xEDA100, dark: 0xC98500)
        default: dynamic(light: 0xE87BA4, dark: 0xD55181)
        }
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        func color(_ hex: UInt32) -> Color {
            Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        }
        return Color(light: color(light), dark: color(dark))
    }
}

/// This month's spending for an API key account, against the budget set
/// on the Mac when there is one.
private struct MonthSpendPanel: View {
    let limit: PlanLimit
    @Environment(\.companionPalette) private var palette

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            let spent = limit.resetsAt.map { $0 <= now } == true ? 0 : limit.dollars ?? 0
            let percent = limit.percent(at: now)
            UsagePanel {
                VStack(alignment: .leading, spacing: 8) {
                    Text("This month")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    HStack(alignment: .firstTextBaseline) {
                        Text(PlanLimit.dollarText(spent))
                            .font(.title2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(palette.ink)
                        Text(limit.budget.map { "of \(PlanLimit.dollarText($0))" } ?? "so far")
                            .foregroundStyle(palette.inkMuted)
                        Spacer()
                        if limit.budget != nil {
                            Text("\(Int(percent.rounded()))%")
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .foregroundStyle(palette.ink)
                        }
                    }
                    if limit.budget != nil {
                        ProgressView(value: percent, total: 100)
                            .tint(UsageColor.color(for: limit, at: now))
                    }
                    if let reset = limit.resetsAt, reset > now {
                        Text("Starts over \(reset.formatted(.dateTime.month(.wide).day())).\(limit.budget == nil ? " Set a monthly budget in Usage on your Mac." : "")")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
            }
        }
    }
}
