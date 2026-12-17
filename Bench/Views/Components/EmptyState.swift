import BenchKit
import SwiftUI

/// An empty or unavailable pane: a symbol, a title and a line of why, laid
/// out like the app's other empty states rather than the system's.
struct EmptyState: View {
    let title: String
    var message: String = ""
    let symbol: String
    var size: EmptyStateScaffold<SymbolEmptyIllustration, EmptyView>.Size = .regular
    /// A button under the message, when there's something to do about it.
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        EmptyStateScaffold(title: title, message: message, size: size, actionTitle: actionTitle, action: action) { appeared in
            SymbolEmptyIllustration(symbol: symbol, appeared: appeared)
        }
        .environment(\.companionPalette, TerminalTheme.shared.chatPalette)
    }
}
