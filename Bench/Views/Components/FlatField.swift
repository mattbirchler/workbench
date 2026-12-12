import SwiftUI

extension View {
    /// The one look for a text box in a sheet: a hairline edge and no
    /// shadow, darker while typing. The view passes its own padding.
    /// Filled a step up from the sheet in the terminal theme's colors;
    /// pass the fill for a box that isn't in a themed sheet.
    func flatField(focused: Bool, fill: Color = TerminalTheme.shared.sheetField) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(Color.primary.opacity(focused ? 0.3 : 0.12)))
    }
}
