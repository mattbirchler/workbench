import SwiftUI

/// Rows that fold away under a header. Opening, they're revealed from the
/// top as the space for them grows; closing, they're covered the same way
/// as it shrinks, and whatever is below follows along.
///
/// A plain `if` can't do the closing half: SwiftUI takes a removed view
/// out of its stack's layout at once, so the rows faded in place while
/// everything below slid up over them. Here the rows stay until they've
/// been covered, and are only then removed, so nothing folded away costs
/// anything while it's hidden.
public struct Fold<Content: View>: View {
    let isOpen: Bool
    @ViewBuilder var content: Content
    @State private var mounted: Bool
    @State private var progress: CGFloat
    @Environment(\.motionLevel) private var motionLevel

    @Environment(\.usesChatMotion) private var inChat
    private var timing: Animation { inChat ? ChatMotion.disclosure : Self.animation }

    public static var animation: Animation { .snappy(duration: 0.2) }

    public init(isOpen: Bool, @ViewBuilder content: () -> Content) {
        self.isOpen = isOpen
        self.content = content()
        _mounted = State(initialValue: isOpen)
        _progress = State(initialValue: isOpen ? 1 : 0)
    }

    public var body: some View {
        Group {
            if mounted {
                FoldReveal(progress: progress) { content }
                    .clipped()
                    .opacity(Double(progress))
                    // Not a transition of its own: the reveal is the animation.
                    .transition(.identity)
            }
        }
        .onChange(of: isOpen) { _, open in
            guard motionLevel != .still else {
                mounted = open
                progress = open ? 1 : 0
                return
            }
            if open {
                // In place first, at no height, then grown: a view that
                // arrives already at full size has nothing to animate from.
                mounted = true
                DispatchQueue.main.async {
                    withAnimation(timing) { progress = 1 }
                }
            } else {
                withAnimation(timing) {
                    progress = 0
                } completion: {
                    if progress == 0 { mounted = false }
                }
            }
        }
    }
}

/// Takes up only part of its content's height, growing to all of it.
private struct FoldReveal: Layout {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let childProposal = subviews.count == 1 ? proposal : ProposedViewSize(width: proposal.width, height: nil)
        var width: CGFloat = 0
        var height: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(childProposal)
            width = max(width, size.width)
            height += size.height
        }
        return CGSize(width: width, height: height * min(max(0, progress), 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let childProposal = ProposedViewSize(width: bounds.width, height: nil)
        var y = bounds.minY
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: childProposal)
            if index + 1 < subviews.count {
                y += subview.sizeThatFits(childProposal).height
            }
        }
    }
}
