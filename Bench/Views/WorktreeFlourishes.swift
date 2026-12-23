import AppKit
import BenchKit
import Observation
import QuartzCore
import SwiftUI

/// Which of the sidebar's worktree rows are coming or going in a way worth
/// showing. A new agent grows out of its project on a line, and a merged
/// one that's cleaned up tucks away under it. A row that shows up or goes
/// for any other reason (folding, a worktree made outside Workbench, a
/// discard) isn't noted here, and only fades.
@Observable
final class WorktreeFlourishes {
    static let shared = WorktreeFlourishes()

    /// New agents' worktrees whose rows are arriving, with their projects.
    private(set) var arriving: [UUID: UUID] = [:]
    /// Counts the times worktrees were tucked away into each project.
    private(set) var landings: [UUID: Int] = [:]
    /// Worktrees being tucked away, and their projects, whose "3 merged"
    /// line goes with the last of them.
    @ObservationIgnored private var leaving: Set<UUID> = []

    /// Longer than any of them takes to play.
    private static var linger: Duration { .seconds(1.2 * Flourish.slowdown) }

    /// Call just before the worktree joins the list.
    func arrive(_ worktree: UUID, in project: UUID) {
        guard Flourish.isInFront else { return }
        arriving[worktree] = project
        Task {
            try? await Task.sleep(for: Self.linger)
            arriving[worktree] = nil
        }
    }

    /// Call just before a cleaned up worktree leaves the list.
    func leave(_ worktree: UUID, from project: UUID?) {
        guard Flourish.isInFront else { return }
        let ids = [worktree, project].compactMap { $0 }
        leaving.formUnion(ids)
        Task {
            try? await Task.sleep(for: Self.linger)
            leaving.subtract(ids)
        }
    }

    /// Call once the last one has gone: the project takes them in.
    func land(in project: UUID) {
        guard Flourish.isInFront else { return }
        landings[project, default: 0] += 1
    }

    func isLeaving(_ id: UUID) -> Bool { leaving.contains(id) }

    /// The id a row's icon reports its place under, while a line is being
    /// drawn to or from it.
    func lineEnd(for id: UUID) -> UUID? {
        arriving[id] != nil || arriving.values.contains(id) ? id : nil
    }
}

/// How a worktree's row, or the line for several merged ones, comes and goes.
struct WorktreeRowTransition: Transition {
    let id: UUID
    let isStill: Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        let flourishes = WorktreeFlourishes.shared
        let arrives = phase != .didDisappear && flourishes.arriving[id] != nil
        let leaves = phase == .didDisappear && flourishes.isLeaving(id)
        let shown = phase.isIdentity || isStill
        content
            .opacity(shown ? 1 : 0)
            // Gone before the row below has moved up into its place.
            .transaction(value: phase) { transaction in
                if leaves, !isStill { transaction.animation = Animation.easeOut(duration: 0.13).flourish }
            }
            // Under the rows above, so it slips beneath them.
            .zIndex(leaves ? -1 : 0)
            .scaleEffect(shown || !(arrives || leaves) ? 1 : arrives ? 0.96 : 0.86, anchor: .leading)
            .offset(x: !shown && arrives ? -10 : 0, y: !shown && leaves ? -24 : 0)
            .transaction(value: phase) { transaction in
                guard !isStill else { return }
                if arrives {
                    // Once the line is most of the way there.
                    transaction.animation = Animation.snappy(duration: 0.26).delay(0.13).flourish
                } else if leaves {
                    transaction.animation = Animation.easeIn(duration: 0.22).flourish
                }
            }
    }
}

/// Where the icons at either end of a new agent's line are.
struct BranchLineEnds: PreferenceKey {
    static let defaultValue: [UUID: Anchor<CGRect>] = [:]
    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Reports where this icon is, for a line that starts or ends at it.
    func branchLineEnd(_ id: UUID?) -> some View {
        anchorPreference(key: BranchLineEnds.self, value: .bounds) { anchor in id.map { [$0: anchor] } ?? [:] }
    }

    /// Draws the lines from projects to agents that have just started,
    /// over the list of rows.
    func branchLines() -> some View {
        overlayPreferenceValue(BranchLineEnds.self) { BranchLines(ends: $0) }
    }
}

private struct BranchLines: View {
    let ends: [UUID: Anchor<CGRect>]
    @Environment(\.motionLevel) private var motionLevel

    var body: some View {
        if !ends.isEmpty, motionLevel != .still {
            let arriving = WorktreeFlourishes.shared.arriving
            GeometryReader { geometry in
                ForEach(arriving.keys.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
                    if let project = arriving[id], let from = ends[project], let to = ends[id] {
                        BranchLine(from: geometry[from], to: geometry[to], color: NSColor(TerminalTheme.shared.added))
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// A line that grows from under the project's icon to the new row's branch
/// mark, which it leaves with a small ring, then fades. Core Animation draws
/// it, since starting an agent keeps the main thread busy.
private struct BranchLine: NSViewRepresentable {
    let from: CGRect
    let to: CGRect
    let color: NSColor

    func makeNSView(context: Context) -> LineView { LineView() }

    func updateNSView(_ view: LineView, context: Context) {
        view.play(from: from, to: to, color: color.cgColor)
    }

    final class LineView: NSView {
        private let line = CAShapeLayer()
        private let ring = CAShapeLayer()
        private static let ringSize: CGFloat = 26
        private var played = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func play(from: CGRect, to: CGRect, color: CGColor) {
            guard let layer, to.midY > from.maxY else { return }
            // Every time, since the row is still sliding in when the line starts.
            place(from: from, to: to)
            guard !played else { return }
            played = true
            let slow = Flourish.slowdown
            line.fillColor = nil
            line.strokeColor = color
            line.lineWidth = 2
            line.lineCap = .round
            line.opacity = 0
            let grow = CABasicAnimation(keyPath: "strokeEnd")
            grow.fromValue = 0
            grow.toValue = 1
            grow.duration = 0.2 * slow
            grow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            fade.keyTimes = [0, 0.55, 1]
            fade.duration = 0.5 * slow
            layer.addSublayer(line)
            line.add(grow, forKey: "grow")
            line.add(fade, forKey: "fade")

            ring.fillColor = nil
            ring.strokeColor = color
            ring.lineWidth = 1.5
            ring.opacity = 0
            let spread = CABasicAnimation(keyPath: "transform.scale")
            spread.fromValue = 0.3
            spread.toValue = 1
            let dim = CABasicAnimation(keyPath: "opacity")
            dim.fromValue = 0.9
            dim.toValue = 0
            let burst = CAAnimationGroup()
            burst.animations = [spread, dim]
            burst.duration = 0.34 * slow
            burst.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + 0.2 * slow
            burst.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.addSublayer(ring)
            ring.add(burst, forKey: "burst")
        }

        private func place(from: CGRect, to: CGRect) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // Down the margin beside the rows, and around into the new one.
            let x = from.minX + 5
            let end = CGPoint(x: to.minX - 1, y: to.midY)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x, y: from.maxY + 1))
            path.addArc(tangent1End: CGPoint(x: x, y: end.y), tangent2End: end, radius: 6)
            path.addLine(to: end)
            line.path = path
            let size = Self.ringSize
            ring.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            ring.position = CGPoint(x: to.midX, y: to.midY)
            ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 1, dy: 1), transform: nil)
            CATransaction.commit()
        }
    }
}

/// A project's icon giving a little as worktrees tuck away under it.
struct LandingNudge: ViewModifier {
    /// Each change plays it once.
    let landings: Int
    @State private var scale: CGFloat = 1
    @Environment(\.motionLevel) private var motionLevel

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .onChange(of: landings) {
                guard motionLevel != .still else { return }
                scale = 0.88
                withAnimation(Animation.snappy(duration: 0.32, extraBounce: 0.25).flourish) { scale = 1 }
            }
    }
}

/// The merged violet passing over the project's row at the same moment.
struct LandingFlash: View {
    let landings: Int
    let cornerRadius: CGFloat
    @State private var opacity = 0.0
    @Environment(\.motionLevel) private var motionLevel

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Theme.Status.merged)
            .opacity(opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: landings) {
                guard motionLevel != .still else { return }
                opacity = 0.26
                withAnimation(Animation.easeOut(duration: 0.4).flourish) { opacity = 0 }
            }
    }
}
