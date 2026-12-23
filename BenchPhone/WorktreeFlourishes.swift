import BenchKit
import Observation
import SwiftUI

/// The Mac sidebar's one-time animations for worktrees, in the phone's
/// list. A new agent grows out of its project on a line, and a merged one
/// that's cleaned up tucks away under it. With Reduce Motion, or while
/// nobody's looking, rows only come and go.
@MainActor
@Observable
final class WorktreeFlourishes {
    static let shared = WorktreeFlourishes()

    /// New agents' worktrees whose rows are arriving.
    private(set) var arriving: Set<UUID> = []
    /// Cleaned up ones, still listed while they go.
    private(set) var leaving: [WorktreeMoves.Departure] = []
    /// The part of those that have started moving.
    private(set) var tucked: Set<UUID> = []
    /// Counts the times worktrees were tucked away into each project.
    private(set) var landings: [UUID: Int] = [:]

    private static let tuckSeconds = 0.22

    /// The list opens a gap for a new row and fades it in, at its own pace
    /// and over any animation begun with it. This waits for most of that.
    static func rowIsIn() async { try? await Task.sleep(for: .seconds(0.16)) }

    /// Call just before the new list shows.
    func note(from old: ProjectsSnapshot, to new: ProjectsSnapshot) {
        guard !UIAccessibility.isReduceMotionEnabled, UIApplication.shared.applicationState == .active else { return }
        let moves = WorktreeMoves(from: old, to: new)
        if !moves.arrived.isEmpty {
            let ids = Set(moves.arrived.keys)
            arriving.formUnion(ids)
            Task {
                // Longer than it takes to play.
                try? await Task.sleep(for: .seconds(0.16 + 1.2 * FlourishPace.slowdown))
                arriving.subtract(ids)
            }
        }
        if !moves.tucked.isEmpty { tuck(moves.tucked) }
    }

    private func tuck(_ departures: [WorktreeMoves.Departure]) {
        let ids = Set(departures.map(\.project.id))
        leaving.append(contentsOf: departures)
        Task {
            withAnimation(Animation.easeIn(duration: Self.tuckSeconds).flourish) { tucked.formUnion(ids) }
            try? await Task.sleep(for: .seconds(Self.tuckSeconds * FlourishPace.slowdown))
            withAnimation(Animation.snappy(duration: 0.25).flourish) { leaving.removeAll { ids.contains($0.project.id) } }
            for project in Set(departures.compactMap(\.project.parentID)) { landings[project, default: 0] += 1 }
            // The rows are gone by then, so none is seen to come back.
            try? await Task.sleep(for: .seconds(0.5 * FlourishPace.slowdown))
            tucked.subtract(ids)
        }
    }
}

extension View {
    /// How a worktree's row comes and goes. `icon` is the middle of its
    /// icon and `elbow` where the line comes down from its project.
    func worktreeRow(_ id: UUID, icon: CGPoint, elbow: CGFloat) -> some View {
        modifier(WorktreeRow(id: id, icon: icon, elbow: elbow))
    }

    /// The project taking in a worktree: its icon gives a little.
    func landingNudge(_ id: UUID) -> some View {
        modifier(LandingNudge(landings: WorktreeFlourishes.shared.landings[id] ?? 0))
    }

    /// And the merged violet passes over its row.
    func landingFlash(_ id: UUID, cornerRadius: CGFloat, outset: CGFloat = 0) -> some View {
        overlay {
            LandingFlash(landings: WorktreeFlourishes.shared.landings[id] ?? 0, cornerRadius: cornerRadius)
                .padding(.horizontal, -outset)
        }
    }
}

private struct WorktreeRow: ViewModifier {
    let id: UUID
    let icon: CGPoint
    let elbow: CGFloat
    @State private var isShown: Bool

    init(id: UUID, icon: CGPoint, elbow: CGFloat) {
        self.id = id
        self.icon = icon
        self.elbow = elbow
        _isShown = State(initialValue: !WorktreeFlourishes.shared.arriving.contains(id))
    }

    func body(content: Content) -> some View {
        let flourishes = WorktreeFlourishes.shared
        let isTucked = flourishes.tucked.contains(id)
        content
            .scaleEffect(isTucked ? 0.86 : isShown ? 1 : 0.96, anchor: .leading)
            .opacity(isTucked || !isShown ? 0 : 1)
            .offset(x: isShown ? 0 : -10, y: isTucked ? -28 : 0)
            .overlay(alignment: .topLeading) {
                if flourishes.arriving.contains(id) { BranchLine(icon: icon, elbow: elbow) }
            }
            .task {
                guard !isShown else { return }
                await WorktreeFlourishes.rowIsIn()
                // Once the line is most of the way there.
                withAnimation(Animation.snappy(duration: 0.26).delay(0.13).flourish) { isShown = true }
            }
    }
}

/// A line that grows from under the project's icon to the new row's, which
/// it leaves with a small ring, then fades.
private struct BranchLine: View {
    let icon: CGPoint
    let elbow: CGFloat
    @State private var grown = false
    @State private var faded = false
    @State private var spread = false

    private var line: Path {
        Path { path in
            // From the foot of the project's icon, above this row.
            path.move(to: CGPoint(x: elbow, y: -10))
            path.addArc(tangent1End: CGPoint(x: elbow, y: icon.y), tangent2End: CGPoint(x: icon.x, y: icon.y), radius: 6)
            path.addLine(to: CGPoint(x: icon.x - 21, y: icon.y))
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            line.trim(from: 0, to: grown ? 1 : 0)
                .stroke(PhoneTheme.added, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .opacity(faded ? 0 : 1)
            Circle()
                .stroke(PhoneTheme.added, lineWidth: 2)
                .frame(width: 56, height: 56)
                .scaleEffect(spread ? 1 : 0.4)
                .opacity(!grown || spread ? 0 : 0.9)
                .position(icon)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            await WorktreeFlourishes.rowIsIn()
            withAnimation(Animation.easeInOut(duration: 0.2).flourish) { grown = true }
            withAnimation(Animation.easeOut(duration: 0.34).delay(0.2).flourish) { spread = true }
            withAnimation(Animation.easeOut(duration: 0.24).delay(0.28).flourish) { faded = true }
        }
    }
}

private struct LandingNudge: ViewModifier {
    /// Each change plays it once.
    let landings: Int
    @State private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .onChange(of: landings) {
                scale = 0.88
                withAnimation(Animation.snappy(duration: 0.32, extraBounce: 0.25).flourish) { scale = 1 }
            }
    }
}

private struct LandingFlash: View {
    let landings: Int
    let cornerRadius: CGFloat
    @State private var opacity = 0.0

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(PhoneTheme.merged)
            .opacity(opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: landings) {
                opacity = 0.26
                withAnimation(Animation.easeOut(duration: 0.4).flourish) { opacity = 0 }
            }
    }
}
