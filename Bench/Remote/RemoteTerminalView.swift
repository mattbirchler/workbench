import AppKit
import BenchKit
import SwiftUI

/// A session's terminal on another Mac, for what the chat doesn't show:
/// the screen as it is there, and the keyboard typing into it.
///
/// It's the other Mac's terminal, at the size it has there, so the text
/// is sized to fit. The rows arrive as plain text, without their colors.
struct RemoteTerminalView: View {
    let client: CompanionClient
    let sessionID: UUID
    let macName: String

    var body: some View {
        let palette = TerminalTheme.shared.chatPalette
        Group {
            if let screen = client.terminalScreens[sessionID] {
                RemoteScreen(screen: screen, ink: NSColor(palette.ink), canvas: NSColor(palette.canvas),
                             label: "Terminal on \(macName)") { input in
                    client.sendTerminalInput(input, sessionID: sessionID)
                }
                .padding(.leading, 6)
            } else {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Loading the terminal").font(ChatStyle.small).foregroundStyle(palette.inkMuted)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
        // The client asks again by itself after reconnecting.
        .onAppear { client.watchTerminal(sessionID: sessionID) }
        .onDisappear { client.unwatchTerminal(sessionID: sessionID) }
    }
}

private struct RemoteScreen: NSViewRepresentable {
    let screen: TerminalScreen
    let ink: NSColor
    let canvas: NSColor
    let label: String
    let send: (TerminalInput) -> Void

    func makeNSView(context: Context) -> RemoteScreenScrollView { RemoteScreenScrollView() }

    func updateNSView(_ view: RemoteScreenScrollView, context: Context) {
        view.backgroundColor = canvas
        view.text.send = send
        view.text.setAccessibilityLabel(label)
        view.show(screen, ink: ink)
    }
}

/// Holds the screen, and scrolls it when it can't be made small enough
/// to fit.
final class RemoteScreenScrollView: NSScrollView {
    let text = RemoteScreenTextView.make()
    private var screen = TerminalScreen(columns: 0, rows: [])
    private var ink = NSColor.textColor
    private var fontSize: CGFloat = 0

    /// Smaller than this can't be read, so the view scrolls instead.
    private static let fontSizes: ClosedRange<CGFloat> = 9...14

    init() {
        super.init(frame: .zero)
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        drawsBackground = true
        documentView = text
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ screen: TerminalScreen, ink: NSColor) {
        guard screen != self.screen || ink != self.ink else { return }
        self.screen = screen
        self.ink = ink
        draw()
    }

    override func layout() {
        super.layout()
        if fittingSize(for: screen) != fontSize { draw() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { window?.makeFirstResponder(text) }
    }

    /// The largest size at which the whole screen fits, in half points.
    private func fittingSize(for screen: TerminalScreen) -> CGFloat {
        guard screen.columns > 0, !screen.rows.isEmpty, bounds.width > 0, bounds.height > 0 else { return Self.fontSizes.upperBound }
        let cell = RemoteScreenTextView.cellSize(fontSize: 100)
        let inset = text.textContainerInset
        let wide = (bounds.width - inset.width * 2) / (cell.width * CGFloat(screen.columns)) * 100
        let tall = (bounds.height - inset.height * 2) / (cell.height * CGFloat(screen.rows.count)) * 100
        let size = (min(wide, tall) * 2).rounded(.down) / 2
        return min(Self.fontSizes.upperBound, max(Self.fontSizes.lowerBound, size))
    }

    private func draw() {
        let isFirst = fontSize == 0
        fontSize = fittingSize(for: screen)
        text.show(screen, fontSize: fontSize, ink: ink)
        // The message box and most questions are at the bottom.
        if isFirst { text.scroll(NSPoint(x: 0, y: max(0, text.frame.height - contentView.bounds.height))) }
    }
}

/// The rows as selectable text. What you type goes to `send`, never into
/// the text itself, which only ever shows what the other Mac says.
final class RemoteScreenTextView: NSTextView {
    var send: ((TerminalInput) -> Void)?
    private var cell = CGSize(width: 8, height: 16)
    private var cursor: TerminalScreen.Cursor?
    private var ink = NSColor.textColor
    /// Set once you scroll back: the cursor's place is only known on the
    /// newest screen. Typing returns there.
    private var isScrolledBack = false
    private var marked = ""
    private var scrollRemainder: CGFloat = 0

    /// Built on TextKit 1, whose lines sit exactly one line height apart.
    static func make() -> RemoteScreenTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let view = RemoteScreenTextView(frame: .zero, textContainer: container)
        view.configure()
        return view
    }

    private func configure() {
        // Editable, so accents and other input methods work.
        isEditable = true
        isSelectable = true
        isRichText = false
        allowsUndo = false
        drawsBackground = false
        insertionPointColor = .clear
        textContainerInset = NSSize(width: 4, height: 6)
        isHorizontallyResizable = false
        isVerticallyResizable = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        writingToolsBehavior = .none
    }

    // MARK: Showing

    /// Menlo, for its line-drawing and block characters.
    private static func font(size: CGFloat) -> NSFont {
        NSFont(name: "Menlo", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static func cellSize(fontSize: CGFloat) -> CGSize {
        let font = font(size: fontSize)
        return CGSize(width: ("M" as NSString).size(withAttributes: [.font: font]).width,
                      height: (fontSize * 1.18).rounded(.up))
    }

    func show(_ screen: TerminalScreen, fontSize: CGFloat, ink: NSColor) {
        let font = Self.font(size: fontSize)
        cell = Self.cellSize(fontSize: fontSize)
        cursor = screen.cursor
        self.ink = ink
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = cell.height
        paragraph.maximumLineHeight = cell.height
        paragraph.lineBreakMode = .byClipping
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink, .paragraphStyle: paragraph]
        let text = NSMutableAttributedString(string: Self.drawable(screen.rows.joined(separator: "\n")), attributes: attributes)
        alignToCells(text)
        let selection = selectedRange()
        textStorage?.setAttributedString(text)
        if NSMaxRange(selection) <= text.length { setSelectedRange(selection) }
        setFrameSize(NSSize(width: (cell.width * CGFloat(screen.columns) + textContainerInset.width * 2).rounded(.up),
                            height: cell.height * CGFloat(screen.rows.count) + textContainerInset.height * 2))
        needsDisplay = true
    }

    /// Icons in shell prompts often come from a font patched to have them,
    /// which this Mac may not have. Blanks read better than "?" boxes.
    static func drawable(_ text: String) -> String {
        func isIcon(_ scalar: Unicode.Scalar) -> Bool {
            scalar.properties.generalCategory == .privateUse && scalar != "\u{f8ff}"  // the Apple logo, which Macs do have
        }
        guard text.unicodeScalars.contains(where: isIcon) else { return text }
        var drawable = String.UnicodeScalarView()
        for scalar in text.unicodeScalars { drawable.append(isIcon(scalar) ? " " : scalar) }
        return String(drawable)
    }

    /// Menlo doesn't have every symbol, and one from another font can be
    /// wider or narrower. Spaces those out to whole cells, so what follows
    /// on the row still lines up with the rows around it.
    private func alignToCells(_ text: NSMutableAttributedString) {
        let string = text.string
        guard !string.utf8.allSatisfy({ $0 < 0x80 }) else { return }
        text.fixAttributes(in: NSRange(location: 0, length: text.length))
        var location = 0
        for character in string {
            let length = character.utf16.count
            defer { location += length }
            // ASCII and the box and block characters are Menlo's own.
            guard let scalar = character.unicodeScalars.first, scalar.value >= 0x80,
                  !(0x2500...0x259f).contains(scalar.value) else { continue }
            let range = NSRange(location: location, length: length)
            let advance = text.attributedSubstring(from: range).size().width
            let wanted = cell.width * CGFloat(TerminalScreen.width(of: character))
            if abs(advance - wanted) > 0.01 {
                text.addAttribute(.kern, value: wanted - advance, range: NSRange(location: location + length - 1, length: 1))
            }
        }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let cursor, !isScrolledBack else { return }
        let block = NSRect(x: textContainerInset.width + CGFloat(cursor.column) * cell.width,
                           y: textContainerInset.height + CGFloat(cursor.row) * cell.height,
                           width: cell.width, height: cell.height)
        ink.withAlphaComponent(window?.firstResponder === self ? 0.45 : 0.2).setFill()
        block.fill()
    }

    // MARK: Typing

    private func type(_ input: TerminalInput) {
        isScrolledBack = false
        send?(input)
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), let key = TerminalKey(event) {
            if key.isForProgram { type(.key(key)) }
            return
        }
        inputContext?.handleEvent(event)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        marked = ""
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        if !text.isEmpty { type(.typed(text)) }
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = (string as? NSAttributedString)?.string ?? string as? String ?? ""
    }

    override func unmarkText() { marked = "" }
    override func hasMarkedText() -> Bool { !marked.isEmpty }
    override func markedRange() -> NSRange {
        marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: marked.utf16.count)
    }

    /// Where an input method puts its list of candidates.
    override func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let row = CGFloat(cursor?.row ?? 0), column = CGFloat(cursor?.column ?? 0)
        let rect = NSRect(x: textContainerInset.width + column * cell.width, y: textContainerInset.height + row * cell.height,
                          width: cell.width, height: cell.height)
        return window?.convertToScreen(convert(rect, to: nil)) ?? .zero
    }

    /// Editing commands have nothing here to edit.
    override func doCommand(by selector: Selector) {}
    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool { false }
    override func cut(_ sender: Any?) { copy(sender) }

    override func paste(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        type(.paste(text))
    }

    override func pasteAsPlainText(_ sender: Any?) { paste(sender) }
    override func pasteAsRichText(_ sender: Any?) { paste(sender) }

    /// Nothing can be dropped: a file here isn't on the other Mac.
    override func updateDragTypeRegistration() { unregisterDraggedTypes() }

    // MARK: Scrolling

    override func scrollWheel(with event: NSEvent) {
        guard let clip = enclosingScrollView?.contentView else { return }
        let distance = event.scrollingDeltaY
        let hasMore = distance > 0 ? clip.bounds.minY > 0 : clip.bounds.maxY < frame.height - 1
        if abs(event.scrollingDeltaX) > abs(distance) || hasMore {
            super.scrollWheel(with: event)
            return
        }
        // All of it is on screen here, so go back through what came before
        // over there.
        scrollRemainder += event.hasPreciseScrollingDeltas ? distance / cell.height : distance * 3
        let lines = Int(scrollRemainder)
        guard lines != 0 else { return }
        scrollRemainder -= CGFloat(lines)
        if lines > 0 { isScrolledBack = true }
        send?(.scroll(lines: lines))
    }
}

extension TerminalKey {
    /// The key an event presses, or nil when it types text.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags
        let code: UInt16 = event.keyCode == 76 ? 36 : event.keyCode  // the number pad's Enter
        let key: Key
        if let name = Name.allCases.first(where: { $0.keyCode == code }) {
            key = .named(name)
        } else if flags.contains(.control) || flags.contains(.command),
                  let text = event.characters(byApplyingModifiers: []), !text.isEmpty {
            key = .character(text)
        } else {
            return nil
        }
        self.init(key, shift: flags.contains(.shift), control: flags.contains(.control),
                  option: flags.contains(.option), command: flags.contains(.command))
    }
}
