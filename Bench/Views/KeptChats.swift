import AppKit
import BenchKit
import SwiftUI

/// The chats you were last in, each kept whole in a view of its own.
///
/// A chat used to be built again every time you came back to its project:
/// every turn on screen, every step in them, all their text laid out, in
/// one long frame before anything was drawn. A terminal never had that
/// wait, because its view belongs to its session and is only moved in and
/// out of the window (see `TerminalHost`). This does the same for chats.
/// A kept chat's view lives in the deck (`ChatDeck`), one view over the
/// main area, and never moves from it. The pane that shows a chat only
/// says where: the chat is put over it, and hidden when the pane goes.
/// It can't be moved into the pane itself, which SwiftUI makes anew for
/// every visit: under a new one, everything in the chat starts over.
/// While it's hidden it's told so (`KeptChatState`), and stops reading
/// its transcript and taking keys. Shown again, it reads what was added
/// while it was away.
///
/// Chats in a split aren't kept: each side there is clipped, ringed and
/// dimmed by its pane, which a view sitting over the pane would cover.
@MainActor
final class KeptChats {
    static let shared = KeptChats()

    /// How many chats are kept. Each holds its drawn rows, so this is a
    /// trade of memory for the wait: enough for the projects you go
    /// between, not every chat that's been open today.
    static let limit = 6

    /// Where the chats live (see `ChatDeck`): one deck to a window, the
    /// main one and each project's own.
    private let decks = NSHashTable<NSView>.weakObjects()

    func add(deck: NSView) { decks.add(deck) }

    private func deck(in window: NSWindow?) -> NSView? {
        guard let window else { return nil }
        return decks.allObjects.first { $0.window === window }
    }
    /// What the window gives its views, for the chats to be given too.
    /// Set after the first panes are made, at launch.
    var environment: SharedEnvironment? {
        didSet { if oldValue == nil { ready() } }
    }

    /// The deck or the environment has only now arrived. At launch a pane
    /// can be made before either, and nothing would bring it round to try
    /// again: the chat you'd quit in stayed empty until you left it and
    /// came back.
    func ready() {
        NotificationCenter.default.post(name: Self.isReady, object: nil)
    }

    static let isReady = Notification.Name("KeptChats.isReady")

    private var views: [UUID: NSHostingView<AnyView>] = [:]
    private var states: [UUID: KeptChatState] = [:]
    /// The tabs in `views`, the one shown longest ago first.
    private var order: [UUID] = []

    /// The view for a tab's chat, made the first time it's asked for.
    /// `root` is given what the chat reads to know whether it's on screen.
    func view(for tabID: UUID, root: (KeptChatState) -> AnyView) -> NSHostingView<AnyView> {
        order.removeAll { $0 == tabID }
        order.append(tabID)
        let state = states[tabID] ?? KeptChatState()
        states[tabID] = state
        state.isShown = true
        if let view = views[tabID] {
            view.rootView = root(state)
            return view
        }
        let view = KeptHost(rootView: root(state))
        // Sized by the pane it's in. Left to itself it would work out its
        // own smallest and largest sizes from the conversation after
        // every change, which means measuring all of it.
        view.sizingOptions = []
        view.safeAreaRegions = []
        // The card it's shown in has round corners at the bottom, and
        // this sits over the card, not in it.
        view.wantsLayer = true
        view.layer?.cornerRadius = TerminalCard.radius - TerminalCard.border
        view.layer?.cornerCurve = .continuous
        view.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        view.layer?.masksToBounds = true
        views[tabID] = view
        trim()
        return view
    }

    /// Puts a chat over the pane that shows it. The chat's view is never
    /// inside the pane: it lives in the deck for as long as it's kept.
    /// Moved under a pane, which SwiftUI makes anew for every visit,
    /// everything in it started over, and the chat was built again all
    /// the same.
    /// `fading` is for a chat turned on over its terminal, which fades
    /// in; one you come back to by its project or tab is simply there.
    func place(_ view: NSView, over pane: NSView, fading: Bool = false) {
        // The deck of the pane's window. A chat whose project moves to
        // another window moves to that window's deck, still whole.
        guard let deck = deck(in: pane.window) else { return }
        let arriving = view.superview !== deck || view.isHidden
        if view.superview !== deck { deck.addSubview(view) }
        // Inside the card's border, which this would cover otherwise:
        // the card's edge then looked a point wider under the tab row
        // than beside it.
        var frame = deck.convert(pane.bounds, from: pane).insetBy(dx: TerminalCard.border, dy: 0)
        frame.size.height -= TerminalCard.border
        if !deck.isFlipped { frame.origin.y += TerminalCard.border }
        if view.frame != frame { view.frame = frame }
        guard arriving else { return }
        view.isHidden = false
        guard fading else { view.alphaValue = 1; return }
        view.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.animator().alphaValue = 1
        }
    }

    /// Sets a chat aside when its pane lets go of it: hidden, at the size
    /// it had, so its text isn't laid out again for nothing.
    /// `window` is the one the pane is leaving. A chat that has already
    /// gone to another window's pane is that pane's now, and stays shown.
    func setAside(_ view: NSView, leaving window: NSWindow? = nil) {
        if let window, let now = view.window, now !== window { return }
        guard let tabID = views.first(where: { $0.value === view })?.key else { return }
        states[tabID]?.isShown = false
        if let responder = view.window?.firstResponder as? NSView, responder.isDescendant(of: view) {
            view.window?.makeFirstResponder(nil)
        }
        view.isHidden = true
    }

    /// Lets go of the chats shown longest ago, past the limit. One that's
    /// on screen stays whatever its turn.
    private func trim() {
        var extra = order.count - Self.limit
        for tabID in order where extra > 0 {
            guard let view = views[tabID], view.superview == nil || view.isHidden else { continue }
            view.removeFromSuperview()
            views[tabID] = nil
            states[tabID] = nil
            order.removeAll { $0 == tabID }
            extra -= 1
        }
    }

    /// Lets go of one tab's chat, when it's being shown some other way.
    func drop(_ tabID: UUID) {
        views[tabID]?.removeFromSuperview()
        views[tabID] = nil
        states[tabID] = nil
        order.removeAll { $0 == tabID }
    }

    /// Lets go of the chats of tabs that are gone.
    func forget(except tabIDs: Set<UUID>) {
        for (tabID, view) in views where !tabIDs.contains(tabID) {
            view.removeFromSuperview()
            views[tabID] = nil
            states[tabID] = nil
        }
        order.removeAll { !tabIDs.contains($0) }
    }

    #if DEBUG
    /// How many chats are kept, for the load test.
    var count: Int { views.count }
    #endif
}

/// A kept chat's view. Aside, it answers no keys: a hidden view is still
/// asked about shortcuts, and Return would otherwise press Allow in a
/// chat you can't see.
private final class KeptHost: NSHostingView<AnyView> {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        isHidden ? false : super.performKeyEquivalent(with: event)
    }
}

/// Whether a kept chat is on screen, for the chat itself to read.
@MainActor @Observable
final class KeptChatState {
    var isShown = true
}

/// Shows a tab's kept chat, filling the space it's given.
struct KeptChatHost<Chat: View>: NSViewRepresentable {
    let tabID: UUID
    @ViewBuilder let chat: Chat

    func makeNSView(context: Context) -> Container {
        let container = Container()
        // Made inside an animation, the chat is being turned on over its
        // terminal, and fades in as it always has.
        container.fades = context.transaction.animation != nil
        updateNSView(container, context: context)
        return container
    }

    func updateNSView(_ container: Container, context: Context) {
        // The kept view is outside this one's hierarchy, so it's handed
        // everything set above here: the stores, the theme, the colors.
        // The kept view is a hierarchy of its own, so it's given what
        // the window's views are. Not this view's whole environment:
        // handed that, the chat started over whenever its pane changed.
        let tabID = tabID, chat = chat
        container.show {
            guard let shared = KeptChats.shared.environment else { return nil }
            return KeptChats.shared.view(for: tabID) { state in
                AnyView(chat.modifier(shared).environment(state))
            }
        }
    }

    static func dismantleNSView(_ container: Container, coordinator: ()) {
        container.show { nil }
    }

    final class Container: NSView {
        /// The chat this pane should show, and the one it has.
        private var wanted: NSView?
        private var current: NSView?
        var fades = false
        /// Set once this pane is on its way out of the window. It can
        /// still be laid out after that, and mustn't take its chat back.
        private var isLeaving = false

        /// Makes the chat this pane should show. Asked again whenever
        /// the pane settles, until there is one to show.
        private var make: () -> NSView? = { nil }
        private var isWaiting = false

        func show(_ make: @escaping () -> NSView?) {
            self.make = make
            wanted = make()
            settle()
        }

        private func settle() {
            guard window != nil, !isLeaving else { return }
            if wanted == nil { wanted = make() }
            if wanted !== current {
                if let current { KeptChats.shared.setAside(current, leaving: window) }
                current = wanted
            }
            if let current { KeptChats.shared.place(current, over: self, fading: fades) }
            // Not shown yet (see `KeptChats.ready`): try again when it can be.
            let shown = current.map { $0.superview != nil && !$0.isHidden } ?? false
            if shown {
                fades = false
            } else if !isWaiting {
                isWaiting = true
                NotificationCenter.default.addObserver(self, selector: #selector(ready), name: KeptChats.isReady, object: nil)
            }
        }

        @objc private func ready() { settle() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { isLeaving = false }
            settle()
        }

        override func layout() {
            super.layout()
            settle()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                isLeaving = true
                if let current { KeptChats.shared.setAside(current, leaving: window) }
                current = nil
            }
            super.viewWillMove(toWindow: newWindow)
        }
    }
}

/// Where kept chats live: one view over the main area that stays for as
/// long as the window does, whichever project or page is showing. Each
/// chat is put over its pane, or hidden. Clicks that miss a chat go
/// through to what's under it.
struct ChatDeck: NSViewRepresentable {
    func makeNSView(context: Context) -> Deck {
        let deck = Deck()
        KeptChats.shared.add(deck: deck)
        return deck
    }

    func updateNSView(_ deck: Deck, context: Context) {}

    final class Deck: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { KeptChats.shared.ready() }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            return hit === self ? nil : hit
        }
    }
}
