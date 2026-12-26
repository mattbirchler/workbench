import BenchKit
import SwiftUI

/// A single palette per page. Some terminal cursors are too close to the
/// background to use directly as the fill of a small control.
extension CompanionPalette {
    static func settings(_ colors: TerminalColors?) -> CompanionPalette {
        guard let colors else { return .mac }
        var palette = mac.themed(with: colors)
        if let accent = colors.accent {
            let fill = accent.readable(on: colors.background, contrast: 4.5)
            let white = TerminalColors.RGB(r: 1, g: 1, b: 1)
            palette.accent = fill.color
            palette.onAccent = white.contrast(on: fill) >= 4.5 ? .white : .black
        }
        return palette
    }
}

struct SettingsTitle: View {
    let section: SettingsSection
    @Environment(\.companionPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Image(benchSymbol: section.symbol)
                .font(.ui(size: 21, weight: .medium))
                .foregroundStyle(palette.accent)
                .frame(width: 42, height: 42)
                .plate(palette, in: RoundedRectangle(cornerRadius: Theme.Radius.card), level: .mark)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(section.title)
                    .font(.ui(size: 23, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle = section.subtitle {
                    Text(subtitle)
                        .font(.ui(size: 13))
                        .foregroundStyle(.primary.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

extension View {
    /// Keep the native picker inside the menu, including its sections,
    /// checkmarks and keyboard navigation. Only the closed face changes.
    func settingsMenu(_ title: String, value: String, width: CGFloat? = nil) -> some View {
        Menu {
            self.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 10) {
                Text(verbatim: value)
                    .truncationMode(.middle)
                if width != nil { Spacer(minLength: 0) }
                Image(benchSymbol: "chevron.up.chevron.down")
                    .font(.ui(size: 9, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.75))
            }
            .frame(width: width)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.secondary)
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

/// Short, mutually exclusive choices. The selected segment uses the
/// same graphite face as the primary action on a Workbench sheet.
struct SettingsSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(label: String, value: Value)]
    @FocusState private var focused: Value?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let selected = selection == option.value
                Button {
                    selection = option.value
                } label: {
                    SteadyWeightText(text: option.label, size: 12, weight: selected ? .semibold : .medium)
                }
                .buttonStyle(selected ? .prominent(.regular) : .quiet(.regular))
                .focused($focused, equals: option.value)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.Fill.subtle, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.Fill.hairline))
        .fixedSize()
        .animation(reduceMotion ? nil : Theme.Motion.state, value: selection)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            guard isEnabled, let index = options.firstIndex(where: { $0.value == focused }) else { return .ignored }
            let next = index + (key.key == .rightArrow ? 1 : -1)
            guard options.indices.contains(next) else { return .ignored }
            selection = options[next].value
            focused = selection
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}
