import AppKit
import BenchKit
import SwiftUI

/// The app's own alert, used in place of `NSAlert`.
///
/// The system draws its alerts on clear glass, which lets whatever is behind
/// them show through the words, worst of all over a dark theme. This one is
/// a solid plate in the theme's colors with the app's own buttons, so it
/// reads the same over anything.
///
/// It's built and run the way an `NSAlert` is (set the texts, add buttons,
/// `runModal()`), and answers with the same responses, so a call site
/// changes only the name of the class.
@MainActor
final class BenchAlert {
    /// One of the alert's buttons, as `addButton(withTitle:)` hands it back.
    @MainActor
    final class Button {
        let title: String
        /// Removes or discards something: drawn in red.
        var hasDestructiveAction = false
        /// Escape (`"\u{1b}"`) makes this the button Escape presses.
        var keyEquivalent = ""

        init(title: String) {
            self.title = title
        }
    }

    var messageText = ""
    var informativeText = ""
    var alertStyle: NSAlert.Style = .informational
    /// Shown between the text and the buttons, at its own size.
    var accessoryView: NSView?
    /// What has the keyboard when the alert opens, like a text field in
    /// `accessoryView`.
    var initialFirstResponder: NSView?
    private(set) var buttons: [Button] = []

    init() {}

    /// An alert that reports an error.
    convenience init(error: Error) {
        self.init()
        let error = error as NSError
        messageText = error.localizedDescription
        informativeText = error.localizedRecoverySuggestion ?? ""
        alertStyle = .warning
    }

    /// The first button added is the main one: Return presses it.
    @discardableResult
    func addButton(withTitle title: String) -> Button {
        let button = Button(title: title)
        buttons.append(button)
        return button
    }

    /// Shows the alert over the front window and waits for an answer:
    /// `.alertFirstButtonReturn` for the first button added, and so on.
    @discardableResult
    func runModal() -> NSApplication.ModalResponse {
        run(over: NSApp.keyWindow ?? NSApp.mainWindow)
    }

    /// The same, over this window. It waits like `runModal()` does; the
    /// answer goes to the handler.
    func beginSheetModal(for window: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        completionHandler?(run(over: window))
    }

    private func run(over parent: NSWindow?) -> NSApplication.ModalResponse {
        let buttons = buttons.isEmpty ? [Button(title: "OK")] : buttons
        let cancel = buttons.firstIndex { $0.keyEquivalent == "\u{1b}" }
            ?? buttons.firstIndex { $0.title == "Cancel" }
            ?? (buttons.count == 1 ? 0 : nil)

        let panel = AlertPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        var answered = false
        let choose = { (index: Int) in
            guard !answered else { return }
            answered = true
            NSApp.stopModal(withCode: NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index))
        }
        panel.pressDefault = { choose(0) }
        panel.pressCancel = cancel.map { index in { choose(index) } }
        panel.pressButton = choose

        let theme = TerminalTheme.shared
        let palette = theme.chatPalette
        let still = AlertMotion.isStill
        let content = AlertFace(title: messageText, message: informativeText, isCritical: alertStyle == .critical,
                                accessory: accessoryView, buttons: buttons, choose: choose, marksLand: !still)
            .modifier(AlertStage())
            .environment(\.companionPalette, palette)
        let host = NSHostingView(rootView: content)
        // Measured while the hosting view still reports a size; with its
        // sizing options cleared it says 0 by 0.
        let size = host.fittingSize
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true

        panel.title = messageText
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The alert draws its own shadow (see `AlertStage`), so the shadow
        // grows and fades with it.
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        // The alert is a window of its own, so it has to be told the
        // theme's look. Nothing here touches the main window's.
        if let scheme = theme.colorScheme {
            panel.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        }
        // Placed by the measured size, not the view's frame: becoming the
        // content of a window that's still 0 by 0 shrinks the view to
        // nothing, and the alert was centered as if it were a point, then
        // grew right and down from the middle of the window.
        panel.contentView = host
        panel.setContentSize(size)
        panel.setFrameOrigin(Self.origin(for: size, over: parent))
        panel.initialFirstResponder = initialFirstResponder

        panel.makeKeyAndOrderFront(nil)
        if let initialFirstResponder { panel.makeFirstResponder(initialFirstResponder) }
        if let layer = host.layer { AlertMotion.arrive(layer, still: still) }
        let response = NSApp.runModal(for: panel)

        // The answer goes back right away, and the alert leaves on its own
        // time: nothing waits for it. It stays above its window until it's
        // gone, and can't be clicked or take the keyboard on the way out.
        panel.isLeaving = true
        panel.ignoresMouseEvents = true
        parent?.makeKeyAndOrderFront(nil)
        guard let layer = host.layer else {
            panel.orderOut(nil)
            return response
        }
        let above = parent.flatMap { $0.isVisible ? $0 : nil }
        above?.addChildWindow(panel, ordered: .above)
        AlertMotion.leave(layer, still: still) {
            above?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        return response
    }

    /// Centered across the window it's about, and a little above its
    /// middle, where an alert sits. The middle of the screen with no window.
    /// `size` is the alert's window, which has `AlertStage.margin` of
    /// nothing around the alert itself.
    private static func origin(for size: CGSize, over parent: NSWindow?) -> CGPoint {
        guard let frame = parent?.frame ?? NSScreen.main?.visibleFrame else { return .zero }
        let margin = AlertStage.margin
        return CGPoint(x: (frame.midX - size.width / 2).rounded(),
                       y: (frame.minY + (frame.height - (size.height - margin * 2)) * 0.58 - margin).rounded())
    }
}

/// How an alert comes and goes. It pops up from a little small and a
/// little low, past its size and back; it leaves quicker than it came,
/// shrinking and sinking as it fades.
///
/// These are Core Animation's own animations on the alert's layer, which
/// keep running while the app is busy: what was asked for often starts
/// work the moment the alert is answered.
@MainActor
private enum AlertMotion {
    /// With the Motion setting on Still, or the system's Reduce Motion on,
    /// an alert only fades.
    static var isStill: Bool {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return true }
        let level = UserDefaults.standard.string(forKey: MotionLevel.key).flatMap(MotionLevel.init) ?? MotionLevel.standard
        return level == .still
    }

    static func arrive(_ layer: CALayer, still: Bool) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.12
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "fade")
        guard !still else { return }
        let pop = CASpringAnimation(perceptualDuration: 0.32, bounce: 0.42)
        pop.keyPath = "transform"
        pop.fromValue = transform(scale: 0.82, rise: -12, in: layer.bounds)
        pop.toValue = CATransform3DIdentity
        pop.duration = pop.settlingDuration
        layer.add(pop, forKey: "move")
    }

    /// Starts from wherever the alert is, in case it's answered while
    /// still arriving. `done` runs once it can't be seen.
    static func leave(_ layer: CALayer, still: Bool, then done: @escaping @MainActor () -> Void) {
        let now = layer.presentation() ?? layer
        let opacity = now.opacity
        let from = now.transform
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated(done) }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = 0
        var moves: [CAAnimation] = [fade]
        if !still {
            let sink = CABasicAnimation(keyPath: "transform")
            sink.fromValue = from
            sink.toValue = transform(scale: 0.9, rise: -8, in: layer.bounds)
            moves.append(sink)
        }
        layer.removeAllAnimations()
        for (index, move) in moves.enumerated() {
            move.duration = 0.15
            move.timingFunction = CAMediaTimingFunction(name: .easeIn)
            // Held at the end: the window is taken away a moment later.
            move.fillMode = .forwards
            move.isRemovedOnCompletion = false
            layer.add(move, forKey: index == 0 ? "fade" : "move")
        }
        CATransaction.commit()
        // Sent now, not at the end of this turn of the run loop, which may
        // be a while if what was asked for is slow.
        CATransaction.flush()
    }

    /// `scale` about the middle of `bounds`, and `rise` points up. A view's
    /// layer is pinned at its corner, so scaling alone would shrink it
    /// toward that corner.
    private static func transform(scale: CGFloat, rise: CGFloat, in bounds: CGRect) -> CATransform3D {
        var transform = CATransform3DMakeTranslation(-bounds.midX, -bounds.midY, 0)
        transform = CATransform3DConcat(transform, CATransform3DMakeScale(scale, scale, 1))
        return CATransform3DConcat(transform, CATransform3DMakeTranslation(bounds.midX, bounds.midY + rise, 0))
    }
}

/// The alert's shadow, and room around the alert for the shadow and for
/// the alert to grow past its size as it arrives. A window's own shadow
/// can't be scaled or faded along with what's in it.
private struct AlertStage: ViewModifier {
    static let margin: CGFloat = 56

    @Environment(\.companionPalette) private var palette

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    AlertFace.shape.fill(palette.canvas).shadow(color: .black.opacity(0.26), radius: 10, y: 6)
                    AlertFace.shape.fill(palette.canvas).shadow(color: .black.opacity(0.36), radius: 0.5)
                }
            }
            .padding(Self.margin)
    }
}

/// A window with no title bar can't take the keyboard unless it says so.
/// Return and Escape are read here, so they work whatever has the focus,
/// a text field included.
///
/// Clicks on the buttons are read here too. SwiftUI holds every button's
/// action until the one it's running has returned, and an alert asked for
/// from a SwiftUI button (a tab's close button, say) waits inside that
/// one. Its own buttons' actions would sit in the queue for good, and the
/// alert could only be answered from the keyboard.
private final class AlertPanel: NSPanel {
    var pressDefault: (() -> Void)?
    var pressCancel: (() -> Void)?
    var pressButton: ((Int) -> Void)?
    /// Answered and on its way out.
    var isLeaving = false
    /// The button the mouse went down on.
    private var buttonDown: Int?

    override var canBecomeKey: Bool { !isLeaving }

    /// Which button is under this point of the window.
    private func button(at point: NSPoint) -> Int? {
        func find(in view: NSView) -> Int? {
            if let mark = view as? ButtonMark.Mark, mark.convert(mark.bounds, to: nil).contains(point) { return mark.index }
            for subview in view.subviews {
                if let index = find(in: subview) { return index }
            }
            return nil
        }
        return contentView.flatMap(find)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            buttonDown = button(at: event.locationInWindow)
        case .leftMouseUp:
            let pressed = buttonDown
            buttonDown = nil
            // SwiftUI sees the click first, for the pressed look and for
            // the action when it can run it. Answering twice does nothing.
            super.sendEvent(event)
            if let pressed, button(at: event.locationInWindow) == pressed { pressButton?(pressed) }
            return
        default:
            break
        }
        if event.type == .keyDown {
            // Not while a text field is still composing a character.
            let composing = (firstResponder as? NSTextView)?.hasMarkedText() ?? false
            let period = event.charactersIgnoringModifiers == "." && event.modifierFlags.contains(.command)
            switch event.keyCode {
            case 36, 76 where !composing:
                pressDefault?()
                return
            case 53 where !composing:
                if let pressCancel { pressCancel() } else { NSSound.beep() }
                return
            default:
                if period, let pressCancel {
                    pressCancel()
                    return
                }
            }
        }
        super.sendEvent(event)
    }
}

/// What the alert shows: a mark, the title, the message, whatever view was
/// handed in, and the buttons.
private struct AlertFace: View {
    let title: String
    let message: String
    let isCritical: Bool
    let accessory: NSView?
    let buttons: [BenchAlert.Button]
    let choose: (Int) -> Void
    /// The mark at the top lands a beat after the alert does.
    var marksLand = false

    @Environment(\.companionPalette) private var palette
    @State private var markLanded = false

    static let shape = RoundedRectangle(cornerRadius: Theme.Radius.dock, style: .continuous)
    private static let width: CGFloat = 320
    private static let padding: CGFloat = 20
    /// A solid red that white text reads on in either look.
    private static let destructive = RGB(hex: 0xD14343).color

    /// Two short buttons sit side by side, the main one on the right.
    /// More of them, or long titles, stack with the main one on top.
    private var sideBySide: Bool {
        buttons.count <= 2 && buttons.map(\.title.count).reduce(0, +) <= 28
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            mark
                .scaleEffect(marksLand && !markLanded ? 0.4 : 1)
                .rotationEffect(.degrees(marksLand && !markLanded ? -18 : 0))
                .padding(.bottom, 14)
                .onAppear {
                    withAnimation(.spring(duration: 0.45, bounce: 0.5).delay(0.06)) { markLanded = true }
                }
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.ink)
                .lineSpacing(1)
                // As tall as its words need: the window is sized to fit
                // this view, and would otherwise settle for one line.
                .fixedSize(horizontal: false, vertical: true)
            if !message.isEmpty {
                messageText
                    .padding(.top, 6)
            }
            if let accessory {
                HostedView(view: accessory)
                    .frame(width: min(max(accessory.frame.width, 80), Self.width - Self.padding * 2),
                           height: max(accessory.frame.height, 20))
                    .padding(.top, 14)
            }
            Group {
                if sideBySide {
                    HStack(spacing: 8) {
                        ForEach(Array(buttons.enumerated()).reversed(), id: \.offset) { index, button in
                            face(button, at: index)
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        ForEach(Array(buttons.enumerated()), id: \.offset) { index, button in
                            face(button, at: index)
                        }
                    }
                }
            }
            .padding(.top, 18)
        }
        .padding(Self.padding)
        .frame(width: Self.width, alignment: .leading)
        .plate(palette, in: Self.shape, level: .window)
    }

    /// The app's icon, or a warning sign when what's asked can't be undone
    /// and something will be lost.
    @ViewBuilder private var mark: some View {
        if isCritical {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 30))
                .foregroundStyle(palette.waiting)
                .frame(height: 44)
                .accessibilityLabel("Warning")
        } else {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        }
    }

    /// The message in the text color, not a muted one: it's what has to be
    /// read before answering. A very long one scrolls.
    @ViewBuilder private var messageText: some View {
        let text = Text(message)
            .font(.system(size: 12.5))
            .foregroundStyle(palette.ink.opacity(0.86))
            .lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        if message.count > 700 {
            ScrollView { text }
                .frame(height: 240)
        } else {
            text
        }
    }

    private func face(_ button: BenchAlert.Button, at index: Int) -> some View {
        SwiftUI.Button(button.title) { choose(index) }
            .buttonStyle(style(for: button, isMain: index == 0))
            .background(ButtonMark(index: index))
    }

    private func style(for button: BenchAlert.Button, isMain: Bool) -> BenchButtonStyle {
        switch (isMain, button.hasDestructiveAction) {
        case (true, true): .bench(.primary, .large, fill: Self.destructive, ink: .white, fullWidth: true)
        // The app's own neutral accent, as on its other main buttons.
        case (true, false): .prominent(.large, fullWidth: true)
        case (false, true): .bench(.destructive, .large, fullWidth: true)
        case (false, false): .bench(.secondary, .large, fullWidth: true)
        }
    }
}

/// Says where a button is, so the alert's window can tell which one a
/// click landed on. It takes no clicks itself.
private struct ButtonMark: NSViewRepresentable {
    final class Mark: NSView {
        var index = 0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    let index: Int

    func makeNSView(context: Context) -> Mark {
        let mark = Mark()
        mark.index = index
        return mark
    }

    func updateNSView(_ mark: Mark, context: Context) {
        mark.index = index
    }
}

/// An AppKit view handed to the alert, like a text field or a pop-up.
private struct HostedView: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}

#if DEBUG
/// A few alerts drawn to PNGs in light and dark, for checking their look.
/// BENCH_RENDER_ALERTS=<folder>.
enum BenchAlertPreview {
    @MainActor static func render(to folder: URL) {
        _ = NSApplication.shared
        let field = NSTextField(string: "Field Notes")
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        let samples: [(String, String, Bool, NSView?, [(String, Bool)])] = [
            ("Discard feat/io-redo?", "The agent's worktree folder is deleted permanently and its local branch is deleted. Anything already pushed stays on GitHub.",
             false, nil, [("Discard", true), ("Cancel", false)]),
            ("Save your changes to Notes.md?", "Your changes will be lost if you don't save them.",
             false, nil, [("Save", false), ("Cancel", false), ("Don't Save", false)]),
            ("Clean up 3 merged worktrees?", "Two of them have changes that were never committed. Those are lost.",
             true, nil, [("Clean Up", true), ("Cancel", false)]),
            ("Rename Project", "", false, field, [("Rename", false), ("Cancel", false)]),
            ("That image is too big", "Pick an image under 8 MB.", false, nil, [("OK", false)]),
        ]
        for (mode, appearance, palette) in [("light", NSAppearance.Name.aqua, CompanionPalette.mac), ("dark", .darkAqua, .mac)] {
            let row = HStack(alignment: .top, spacing: 24) {
                ForEach(Array(samples.enumerated()), id: \.offset) { _, sample in
                    AlertFace(title: sample.0, message: sample.1, isCritical: sample.2, accessory: sample.3,
                              buttons: sample.4.map { title, destructive in
                                  let button = BenchAlert.Button(title: title)
                                  button.hasDestructiveAction = destructive
                                  return button
                              }, choose: { _ in })
                }
            }
            .padding(30)
            .background(palette.canvas)
            .environment(\.companionPalette, palette)
            let host = NSHostingView(rootView: row)
            let size = host.fittingSize
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            host.setFrameSize(size)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("alerts-\(mode).png"))
        }
    }
}
#endif
