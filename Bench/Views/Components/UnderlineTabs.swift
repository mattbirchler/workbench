import SwiftUI

/// Plain text tabs with the open one underlined in the accent: how the app
/// switches between views of the same thing, like the tabs over the main
/// view and in the right sidebar. A choice of setting stays a segmented
/// control; this is for showing one view or another.
struct UnderlineTabs<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(title: String, value: Value)]
    var size: CGFloat = Theme.TypeScale.ui

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                UnderlineTab(title: option.title, size: size, isSelected: selection == option.value) {
                    selection = option.value
                }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

private struct UnderlineTab: View {
    let title: String
    let size: CGFloat
    let isSelected: Bool
    let select: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: select) {
            Text(title)
                .font(.ui(size: size, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.primary : isHovering ? Color.primary.opacity(0.85) : Color.secondary)
                .padding(.horizontal, size < Theme.TypeScale.ui ? 6 : 8)
                .padding(.vertical, size < Theme.TypeScale.ui ? 4 : 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { TabUnderline(isOpen: isSelected) }
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.hover, value: isHovering)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
