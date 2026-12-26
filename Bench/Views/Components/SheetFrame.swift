import SwiftUI

/// How wide a sheet is. A few sizes, so sheets that follow one another
/// (pick tickets, then review them) don't each land a little different.
enum SheetWidth: CGFloat {
    /// A short form: a name and a couple of choices.
    case compact = 440
    /// Most sheets: a prompt and its details.
    case regular = 520
    /// Lists of cards to check, and steps with a lot to read.
    case wide = 620
    /// A sheet with a terminal in it, which needs the columns.
    case terminal = 640
    /// Two panels side by side, each about as wide as in the window.
    case comparison = 700
}

extension View {
    /// The one frame for a sheet: the same space around its contents, one
    /// of a few widths, and the terminal theme's colors behind it.
    func sheetFrame(_ width: SheetWidth) -> some View {
        padding(20)
            .frame(width: width.rawValue)
            .terminalSheet()
    }

    /// A one-line text field in a sheet, drawn like the sheet's other text
    /// boxes rather than with the system's bezel.
    func flatTextField() -> some View { modifier(FlatTextField()) }
}

private struct FlatTextField: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.ui(size: 13))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .focused($focused)
            .flatField(focused: focused)
    }
}
