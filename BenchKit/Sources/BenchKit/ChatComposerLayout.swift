import Foundation

/// Space below the conversation header, already clear of the keyboard and
/// outer padding. Reserve the controls before allocating room to cards or text.
public struct ChatComposerLayout {
    public let panelHeight: CGFloat
    public let lines: Int

    public init(height: CGFloat, lineHeight: CGFloat, controls: CGFloat,
                panelContent: CGFloat, expanded: Bool) {
        let line = max(1, lineHeight)
        let available = max(0, height - controls)
        // Give up reading room first on a very short screen. A tappable
        // progress row and at least one line of input take precedence.
        let context = expanded ? 0 : min(3 * line, max(0, available - 2 * line - 44))
        let remaining = available - context
        let input = remaining >= 44 + 2 * line ? 2 * line : line
        panelHeight = min(panelContent, max(0, remaining - input))
        let fit = max(1, Int((remaining - panelHeight) / line))
        // An inline draft shouldn't consume the whole transcript even when
        // there are no cards. The expanded editor gets all remaining lines.
        lines = expanded ? fit : min(fit, max(2, Int(height * 0.4 / line)))
    }
}
