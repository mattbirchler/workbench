import SwiftUI

/// A group's name over its card, in sentence case, with an optional count
/// after it. The one header style for Settings, Overview and the other
/// pages, so groups read the same everywhere.
struct SectionHeader: View {
    let title: String
    var count: Int?

    init(_ title: String, count: Int? = nil) {
        self.title = title
        self.count = count
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
            if let count {
                Text(verbatim: "\(count)")
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .rolls(with: count)
            }
        }
        .font(.ui(size: Theme.TypeScale.bodySmall))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
