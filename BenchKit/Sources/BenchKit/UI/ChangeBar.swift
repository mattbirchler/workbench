import SwiftUI

/// What's committed and what isn't.
public struct ChangeSplit: Equatable, Sendable {
    public let uncommitted: ChangeTotals
    public let committed: ChangeTotals
    /// The generated part of the two above.
    public let uncommittedGenerated: ChangeTotals
    public let committedGenerated: ChangeTotals

    public init(_ snapshot: ChangesSnapshot) {
        let dirty = snapshot.staged + snapshot.unstaged
        uncommitted = ChangeTotals(dirty)
        committed = ChangeTotals(snapshot.againstBase)
        uncommittedGenerated = ChangeTotals(dirty.filter(\.isGenerated))
        committedGenerated = ChangeTotals(snapshot.againstBase.filter(\.isGenerated))
    }

    /// How much of what wasn't committed here is in `new`, 0 to 1.
    func share(committedIn new: ChangeSplit) -> Double {
        guard uncommitted.lines > 0 else { return 1 }
        return 1 - min(1, Double(new.uncommitted.lines) / Double(uncommitted.lines))
    }

    /// What to draw at the moment.
    public struct Shown {
        /// The latest split, except while a commit plays.
        public let split: ChangeSplit
        /// How far solid color has crossed the stripes.
        public let sealed: Double
        /// The stripes have turned solid, and the bar is switching over.
        public let isSealed: Bool
    }
}

/// Plays a commit over whatever draws the numbers: solid color crosses the
/// bar's stripes from one end to the other, and then the counts catch up.
/// Anything else that changes the numbers just shows.
public struct SealedChanges<Content: View>: View {
    private struct Change: Equatable {
        let split: ChangeSplit
        let mark: CommitMark
    }

    private let split: ChangeSplit
    private let mark: CommitMark
    private let plays: () -> Bool
    private let content: (ChangeSplit.Shown) -> Content
    @State private var shown: ChangeSplit
    @State private var sealed = 0.0
    @State private var isSealed = false
    /// Counts the plays, so one cut short doesn't finish over the next.
    @State private var play = 0

    /// `plays` says whether motion is wanted right now.
    public init(snapshot: ChangesSnapshot, mark: CommitMark, plays: @escaping () -> Bool,
                @ViewBuilder content: @escaping (ChangeSplit.Shown) -> Content) {
        split = ChangeSplit(snapshot)
        self.mark = mark
        self.plays = plays
        self.content = content
        _shown = State(initialValue: split)
    }

    public var body: some View {
        content(ChangeSplit.Shown(split: shown, sealed: sealed, isSealed: isSealed))
            .onChange(of: Change(split: split, mark: mark)) { update(from: $0, to: $1) }
    }

    private func update(from old: Change, to new: Change) {
        play += 1
        guard old.mark.isCommitted(in: new.mark), old.split.uncommitted.lines > 0, plays() else {
            shown = new.split
            sealed = 0
            isSealed = false
            return
        }
        let thisPlay = play
        let share = old.split.share(committedIn: new.split)
        sealed = 0
        isSealed = false
        withAnimation(CommitSeal.wipe) {
            sealed = share
        } completion: {
            guard play == thisPlay else { return }
            // The bar already looks the way it will, so it just switches.
            // The counts under it are what settle. With everything
            // committed the stripes stay solid as they go.
            isSealed = true
            if share < 1 { sealed = 0 }
            withAnimation(CommitSeal.settle) { shown = new.split }
        }
    }
}

/// Lines added, then lines removed, then generated ones in gray, each part as wide as its share.
public struct ChangeBar: View, Animatable {
    /// The palette it's drawn in: each app's own green and red.
    public struct Colors {
        var added, removed, empty: Color

        public init(added: Color, removed: Color, empty: Color) {
            self.added = added
            self.removed = removed
            self.empty = empty
        }
    }

    let uncommitted: ChangeTotals
    let committed: ChangeTotals
    let uncommittedGenerated: Int
    let committedGenerated: Int
    let colors: Colors
    /// How much of the stripes solid color has crossed, as one length.
    nonisolated var sealed = 0.0
    /// Goes to its new widths without sliding there.
    var switches = false
    @Environment(\.motionLevel) private var motionLevel

    public init(_ shown: ChangeSplit.Shown, colors: Colors) {
        let split = shown.split
        uncommitted = split.uncommitted.without(split.uncommittedGenerated)
        committed = split.committed.without(split.committedGenerated)
        uncommittedGenerated = split.uncommittedGenerated.lines
        committedGenerated = split.committedGenerated.lines
        self.colors = colors
        sealed = shown.sealed
        switches = shown.isSealed
    }

    nonisolated public var animatableData: Double {
        get { sealed }
        set { sealed = newValue }
    }

    public static let generatedColor = Color.secondary.opacity(0.5)

    private struct Part: Identifiable {
        let id: Int
        let lines: Int
        let color: Color
        let striped: Bool
    }

    private var parts: [Part] {
        [
            Part(id: 0, lines: committed.additions, color: colors.added, striped: false),
            Part(id: 1, lines: uncommitted.additions, color: colors.added, striped: true),
            Part(id: 2, lines: committed.deletions, color: colors.removed, striped: false),
            Part(id: 3, lines: uncommitted.deletions, color: colors.removed, striped: true),
            Part(id: 4, lines: committedGenerated, color: Self.generatedColor, striped: false),
            Part(id: 5, lines: uncommittedGenerated, color: Self.generatedColor, striped: true),
        ].filter { $0.lines > 0 }
    }

    public var body: some View {
        GeometryReader { geometry in
            let parts = parts
            let lines = CGFloat(max(1, parts.reduce(0) { $0 + $1.lines }))
            // Every part gets enough to be seen, and shares out the rest.
            let least: CGFloat = 4, gap: CGFloat = 2
            let room = max(0, geometry.size.width - gap * CGFloat(max(0, parts.count - 1)) - least * CGFloat(parts.count))
            let width = { (part: Part) in least + room * CGFloat(part.lines) / lines }
            HStack(spacing: gap) {
                if parts.isEmpty { Rectangle().fill(colors.empty) }
                ForEach(parts) { part in
                    BarFill(color: part.color, striped: part.striped)
                        .overlay(alignment: .leading) {
                            if part.striped, sealed > 0 {
                                let stripes = parts.filter(\.striped)
                                let before = stripes.prefix { $0.id != part.id }.reduce(0) { $0 + width($1) }
                                let reach = stripes.reduce(0) { $0 + width($1) } * sealed - before
                                part.color.frame(width: min(max(0, reach), width(part)))
                                    // A bright edge, while it's on its way across.
                                    .overlay(alignment: .trailing) {
                                        if reach > 0, reach < width(part) { Color.white.opacity(0.75).frame(width: 2) }
                                    }
                            }
                        }
                        .frame(width: width(part))
                        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .animation(motionLevel == .still || switches ? nil : CommitSeal.settle, value: parts.map(\.lines))
        }
        .accessibilityHidden(true)
    }
}

/// A flat color, or that color in stripes for what isn't committed.
public struct BarFill: View {
    let color: Color
    let striped: Bool

    public init(color: Color, striped: Bool) {
        self.color = color
        self.striped = striped
    }

    public var body: some View {
        if striped {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color.opacity(0.35)))
                var stripes = Path()
                var x = -size.height
                while x < size.width {
                    stripes.move(to: CGPoint(x: x, y: size.height))
                    stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += 5
                }
                context.stroke(stripes, with: .color(color), lineWidth: 2)
            }
        } else {
            color
        }
    }
}
