import OSLog
import SwiftUI

/// Keeps a screen above the keyboard even when the system doesn't.
///
/// The system shrinks a screen's safe area when the keyboard comes up, and
/// nearly always that's all it takes. Now and then it doesn't, and the
/// expanded message box ran under the keyboard with every button out of
/// reach. So this compares where the screen ends with where the keyboard
/// really is, and makes up any difference. Usually there's none.
struct KeyboardClearance: ViewModifier {
    /// Only while a field on this screen is being typed in: a sheet's
    /// keyboard is the sheet's business.
    let isTyping: Bool
    /// Where this screen ends, and where the keyboard starts, in the window.
    @State private var bottom: CGFloat = 0
    @State private var keyboardTop: CGFloat?
    @State private var extra: CGFloat = 0

    private struct Edges: Equatable {
        var bottom: CGFloat
        var keyboardTop: CGFloat?
        var isTyping: Bool

        var overlap: CGFloat {
            guard isTyping, let keyboardTop else { return 0 }
            let overlap = bottom - keyboardTop
            return overlap > 1 ? overlap : 0
        }
    }

    func body(content: Content) -> some View {
        let edges = Edges(bottom: bottom, keyboardTop: keyboardTop, isTyping: isTyping)
        content
            .padding(.bottom, extra)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom = $0 }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                keyboardTop = Self.top(of: note)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardTop = nil
            }
            .task(id: edges) {
                // The keyboard says where it's going before the screen has
                // made room, so give the system its chance first.
                if edges.overlap > 0 {
                    do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                    Self.log.notice("The keyboard covered \(edges.overlap) points of the chat")
                }
                guard extra != edges.overlap else { return }
                withAnimation(.snappy) { extra = edges.overlap }
            }
    }

    private static let log = Logger(subsystem: "me.birchtree.Bench", category: "Keyboard")

    /// The top of a keyboard that's attached to the bottom of the window.
    /// Nil for a floating one, which people put where they want it.
    private static func top(of note: Notification) -> CGFloat? {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return nil }
        let inWindow = window.convert(frame, from: window.screen.coordinateSpace)
        guard inWindow.width >= window.bounds.width * 0.9, inWindow.maxY >= window.bounds.maxY - 1,
              inWindow.minY < window.bounds.maxY else { return nil }
        return inWindow.minY
    }
}
