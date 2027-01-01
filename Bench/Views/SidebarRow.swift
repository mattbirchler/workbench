import AppKit
import BenchKit
import SwiftUI

/// What a sidebar row says about a project, on this Mac or another, as
/// plain data. `ProjectRow` and `RemoteProjectRow` each build one from
/// their own sources, and `SidebarRowBody` draws it the same way for both.
struct SidebarRowModel {
    var name: String
    /// The name's tooltip, when it says more than the name: a worktree's
    /// adds its branch.
    var nameHelp: String?
    /// A worktree is marked by a branch glyph in place of its icon.
    var isWorktree: Bool
    var icon: ProjectIconSource
    var activity: TabActivity
    /// While Claude works or waits: when that began, and what it's doing.
    var timer: ActiveTimerModel?
    /// What the tab behind the timer is working on: its name, Claude's
    /// title for the task, or your prompt. With several agents going, the
    /// current step alone doesn't say which job is which.
    var task: String?
    /// Claude's steps for the work under way, when it keeps a list.
    var checklist: [ChecklistItem]?
    /// The branch the project is on when that isn't its default one. Shown
    /// under the name whatever else is going on. A worktree has none: its
    /// name says it.
    var branch: String?
    /// A quiet row's second line.
    var status: RowStatus?
    /// What Claude is asking, while the row waits on you.
    var waiting: WaitingPrompt?
    /// A turn that finished while you weren't looking, for a row that's done.
    var finished: FinishedSummary?
    /// The latest finished turn, seen or not, for a quiet Standard row.
    var lastFinish: FinishedSummary?
    /// A note in place of the status line.
    var notice: Notice?
    /// Every Claude tab, for a project with several: the card describes
    /// one tab in full and gives each of the others a line.
    var tabs: [TabLine] = []
    /// Claude in another project edited this one.
    var editedFrom: EditedFrom?
    /// For a project on another Mac: that Mac's name, in a pill after the project's.
    var macName: String?
    /// For an agent started from a Linear ticket or a GitHub issue: the
    /// ticket, like "ENG-412" or "#192", in a pill. It leads the line
    /// under the name, so the name keeps the row's width. A compact row
    /// has no such line, and shows it after the name.
    var ticket: String?
    /// Where the ticket lives, "Linear" or "GitHub", for its tooltip.
    var ticketService = "Linear"
    var notifiesPhone = false
    /// The project is in a window of its own, and a click goes to it.
    var isWindowed = false
    /// The number shown while Command is held, in place of the activity mark.
    var shortcut: Int?
    /// Set while the name is being edited in place.
    var rename: Rename?
    /// For a project with worktrees or projects listed under it: whether they're
    /// folded away, and what the hidden ones are up to.
    var fold: WorktreeFold?
    /// Set while a line is drawn between a project and its new agent, for
    /// both rows: what the icon reports its place under.
    var lineEnd: UUID?
    /// Counts the times merged worktrees were tucked away into the project.
    var landings = 0

    struct WorktreeFold {
        var isFolded: Bool
        /// How many are hidden. The one on screen never is.
        var hiddenCount = 0
        /// What the hidden ones are doing that's worth knowing, if anything.
        var activity: TabActivity?
        /// What's listed under it.
        var noun = "Worktrees"
    }

    enum Notice {
        /// Claude was stopped by the app restarting.
        case stoppedByRestart
        /// A merged agent's worktree is waiting to be cleaned up: what would be lost.
        case leftovers(String)
    }

    struct EditedFrom {
        /// The project whose Claude made the edits.
        var name: String
        /// True while that Claude is still at it.
        var isLive: Bool
    }

    struct Rename {
        /// Shown while the field is empty: the folder's name, or an
        /// agent's automatic one.
        var placeholder: String
        /// The name as it is now.
        var name: String
    }
}

/// Where a row's icon comes from: a project on this Mac and its image, or
/// one on another Mac and the PNG that Mac sent.
enum ProjectIconSource {
    case local(Project, NSImage?)
    case remote(CompanionProject, Data?)
}

struct ActiveTimerModel {
    var since: Date
    /// What Claude is doing, in words.
    var action: String?
    /// The tab it's about, when the project has several.
    var tabID: UUID?
}

struct WaitingPrompt {
    var question: String?
    /// The tool it wants to run, for a plain allow-or-deny question.
    var action: String?
    /// True when Allow and Deny buttons can answer it from here.
    var canAnswer: Bool
}

struct FinishedSummary {
    var recap: String
    var at: Date?
    /// What's left uncommitted.
    var changes: [FileChange] = []
    /// The tab that finished, when the project has several.
    var tabID: UUID?
}

/// What a row's buttons and field do; the row that owns the project fills these in.
struct SidebarRowActions {
    var allow: () -> Void = {}
    var deny: () -> Void = {}
    var cleanUp: () -> Void = {}
    /// Finishes renaming: the new name to save, or nil to keep the old one.
    var rename: (String?) -> Void = { _ in }
    /// Starts an agent on its own branch. Set on the row of the project
    /// you're in, which shows a button for it.
    var newAgent: (() -> Void)?
    /// Opens the row's Linear ticket, for a row that has one.
    var openTicket: (() -> Void)?
    /// Folds or unfolds the project's worktrees.
    var toggleFold: () -> Void = {}
}

/// After a project's name when it has worktrees: a chevron that folds
/// them away. Folded, it says how many are hidden and shows the mark of
/// the one that needs you most, so folding hides nothing urgent.
private struct WorktreeFoldButton: View {
    let fold: SidebarRowModel.WorktreeFold
    let toggle: () -> Void
    @State private var isHovering = false

    var body: some View {
        let label = "\(fold.isFolded ? "Show" : "Hide") \(fold.noun)"
        Button(action: toggle) {
            HStack(spacing: 4) {
                if let activity = fold.activity {
                    ActivityIndicator(activity: activity, size: 8)
                }
                if fold.hiddenCount > 0 {
                    Text("\(fold.hiddenCount)")
                        .font(.ui(size: Theme.TypeScale.meta, weight: .semibold).monospacedDigit())
                        .rolls(with: fold.hiddenCount)
                }
                Image(benchSymbol: "chevron.right")
                    .font(.ui(size: 8, weight: .bold))
                    .rotationEffect(.degrees(fold.isFolded ? 0 : 90))
            }
            .foregroundStyle(isHovering ? .primary : .secondary)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 16)
            .background(Color.primary.opacity(isHovering ? 0.12 : fold.isFolded ? 0.07 : 0), in: Capsule())
            // A little past the capsule, which is small to aim at.
            .contentShape(Rectangle().inset(by: -3))
        }
        .buttonStyle(.pressableChip)
        .fixedSize()
        // Taller than the name, which mustn't make the row taller.
        .padding(.vertical, -2)
        .onHover { isHovering = $0 }
        .help(label)
        .accessibilityLabel(fold.noun)
        .accessibilityValue(fold.isFolded ? "Collapsed, \(fold.hiddenCount) hidden" : "Expanded")
    }
}

/// "Hide Worktrees" or "Show Worktrees", for a project's right-click menu.
struct WorktreeFoldMenuItem: View {
    @Environment(AppStore.self) private var store
    let projectID: UUID
    var noun = "Worktrees"

    /// What a project on this Mac has listed under it, or nil for nothing.
    static func noun(for project: Project, in store: AppStore) -> String? {
        guard !project.isWorktree else { return nil }
        let hasWorktrees = !store.worktrees(of: project.id).isEmpty
        if store.projectsInside(project.id).isEmpty { return hasWorktrees ? "Worktrees" : nil }
        return hasWorktrees ? "Projects and Worktrees" : "Projects"
    }

    var body: some View {
        let isFolded = store.foldedProjects.contains(projectID)
        Button("\(isFolded ? "Show" : "Hide") \(noun)") { store.setFolded(projectID, !isFolded) }
    }
}

/// A round chip with a plus at the trailing edge of the row of the
/// project you're in: starts Claude on its own branch and worktree. While
/// the pointer is over the row it grows the word "Agent", so it says what
/// it does without taking room from the project's name the rest of the time.
struct NewAgentButton: View {
    static let collapsedWidth: CGFloat = 22
    static let height: CGFloat = 20
    /// True while the pointer is anywhere over the row.
    let isRowHovering: Bool
    let action: () -> Void
    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = Capsule(style: .continuous)
        Button(action: action) {
            HStack(spacing: 3) {
                BenchIcon("plus")
                    .font(.ui(size: 9.5, weight: .bold))
                if isRowHovering {
                    Text("Agent")
                        .font(.ui(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
            .foregroundStyle(isHovering ? Theme.onAccent : Color.primary)
            .padding(.horizontal, 6)
            .frame(minWidth: Self.collapsedWidth, minHeight: Self.height)
            .background { face(shape) }
            .contentShape(shape)
        }
        .buttonStyle(.pressableChip)
        .playsIcons()
        .fixedSize()
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isRowHovering)
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help("New Agent on a Branch: start an agent on its own branch and worktree (⇧⌘N)")
        .accessibilityLabel("New Agent on a Branch")
    }

    /// Matches BenchButtonStyle's secondary and primary recipes so the chip
    /// stays crisp over tinted activity cards in both light and dark modes.
    @ViewBuilder
    private func face(_ shape: Capsule) -> some View {
        let dark = colorScheme == .dark
        if isHovering {
            shape.fill(Theme.accent.gradient)
                .shadow(color: .black.opacity(0.24), radius: 1, y: 1)
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.45 : 0.22), .white.opacity(0)],
                                                      startPoint: .top, endPoint: .center), lineWidth: 1)
                }
        } else if !dark {
            ZStack {
                ZStack {
                    shape.fill(.black).shadow(color: .black.opacity(0.09), radius: 1.5, y: 1)
                    shape.fill(.black).blendMode(.destinationOut)
                }
                .compositingGroup()
                shape.fill(LinearGradient(colors: [.white.opacity(0.92), .white.opacity(0.74)],
                                          startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
            }
        } else {
            ZStack {
                ZStack {
                    shape.fill(.black).shadow(color: .black.opacity(0.18), radius: 0.75, y: 1)
                    shape.fill(.black).blendMode(.destinationOut)
                }
                .compositingGroup()
                shape.fill(LinearGradient(colors: [Color.primary.opacity(0.10), Color.primary.opacity(0.05)],
                                          startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
            }
        }
    }
}

/// Everything inside a project row: its icon, name, what Claude is doing
/// or did, and the activity mark or shortcut at the trailing edge.
struct SidebarRowBody: View {
    let model: SidebarRowModel
    let isSelected: Bool
    /// Recent and Inactive: a smaller icon, a lighter name, no status line.
    let compact: Bool
    let actions: SidebarRowActions
    /// True while the pointer is over the row, which lets the new agent
    /// button show its label.
    var isHovering = false
    @AppStorage(SidebarLayout.key) private var layout = SidebarLayout.standard
    /// Where the new agent button's collapsed chip sits in the row, and
    /// how wide the chip is right now. It grows over the row's text, so
    /// the row's layout never changes when it says "Agent".
    @State private var agentSlot = CGRect.zero
    @State private var agentWidth: CGFloat = NewAgentButton.collapsedWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let space = "SidebarRowBody"
    private static let maskOutset: CGFloat = 2

    var body: some View {
        // Standard rows in the tray have room for what the agent is doing and did.
        let standard = !compact && layout == .standard
        HStack(alignment: standard ? .top : .center, spacing: compact ? 8 : 10) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                if standard {
                    // The chip and activity mark share the name's line, so
                    // the lines under it run the full width of the row.
                    HStack(spacing: 10) {
                        title
                        Spacer(minLength: 0)
                        trailingControls(standard: true)
                    }
                } else {
                    title
                }
                if !compact, let branch = model.branch {
                    BranchPill(branch: branch)
                        .padding(.vertical, 2)
                }
                detail(standard: standard)
                if standard, model.tabs.count > 1 {
                    OtherTabsList(lines: model.tabs.filter { $0.id != describedTabID(standard: standard) })
                        .padding(.top, 4)
                }
            }
            if !standard {
                Spacer(minLength: 0)
                trailingControls(standard: false)
            }
        }
        .coordinateSpace(.named(Self.space))
        // The hint draws over the trailing edge rather than taking a place
        // in the row, so holding Command doesn't reflow the text. Text
        // that runs that far fades out under it. The same goes for the new
        // agent chip while it's wide.
        .mask { rowMask }
        .overlay(alignment: .topLeading) {
            if showsNewAgent, let newAgent = actions.newAgent, agentSlot != .zero {
                NewAgentButton(isRowHovering: isHovering, action: newAgent)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { agentWidth = width }
                    }
                    // Its trailing edge on the slot's, so it grows leftward.
                    .frame(width: agentSlot.maxX, height: NewAgentButton.height, alignment: .trailing)
                    .offset(y: agentSlot.midY - NewAgentButton.height / 2)
                    .opacity(model.shortcut == nil ? 1 : 0)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: standard ? .topTrailing : .trailing) {
            if let shortcut = model.shortcut {
                Text("⌘\(shortcut)")
                    .font(.ui(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .padding(.top, standard ? 2 : 0)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, compact ? 8 : 9)
        .padding(.vertical, compact ? 4 : (model.isWorktree ? 5.5 : 7))
    }

    /// What of the row shows: all of it, a little past its edges so a mark
    /// drawn slightly bigger than its box (the green check) isn't cut flat,
    /// less a fade at the trailing edge under the ⌘ hint, or beside the new
    /// agent chip while it's wide. Built only from shapes that show: a cut
    /// out with a blend mode in an offscreen layer sometimes came out empty,
    /// blanking the whole row until the pointer passed over it.
    @ViewBuilder
    private var rowMask: some View {
        let outset = Self.maskOutset
        if model.shortcut != nil {
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 8)
                Color.clear.frame(width: 20 + outset)
            }
            .padding([.leading, .vertical], -outset)
        } else if showsNewAgent, agentWidth > NewAgentButton.collapsedWidth + 0.5 {
            // Only beside the chip, so lines under it keep their full width.
            let start = agentSlot.maxX - agentWidth - 4
            let top = agentSlot.midY - NewAgentButton.height / 2
            VStack(spacing: 0) {
                Color.black.frame(height: max(0, top + outset))
                HStack(spacing: 0) {
                    Color.black.frame(width: max(0, start - 8 + outset))
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 8)
                    Color.clear.frame(width: max(0, agentSlot.minX - start))
                    Color.black
                }
                .frame(height: NewAgentButton.height)
                Color.black
            }
            .padding(-outset)
        } else {
            Color.black.padding(-outset)
        }
    }

    @ViewBuilder
    private var title: some View {
        if let rename = model.rename {
            SidebarRowNameField(rename: rename, finish: actions.rename)
        } else {
            nameLine
        }
    }

    /// The new agent chip's slot and the activity mark, at the trailing edge.
    @ViewBuilder
    private func trailingControls(standard: Bool) -> some View {
        // In the row rather than under it: a row of its own under the
        // selected project made the whole list shift on every switch.
        // Only the collapsed chip's room is kept here. The chip itself
        // draws over the row (below), so growing "Agent" on hover
        // doesn't narrow the text beside it and rewrap the lines. On a
        // Standard row the slot takes no height, so the name's line
        // keeps its own.
        if showsNewAgent {
            Color.clear
                .frame(width: NewAgentButton.collapsedWidth, height: standard ? 0 : NewAgentButton.height)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { agentSlot = $0 }
        }
        ActivityIndicator(activity: model.activity, size: 11)
            .opacity(model.shortcut == nil ? 1 : 0)
    }

    private var showsNewAgent: Bool { actions.newAgent != nil && model.rename == nil }

    @ViewBuilder
    private var icon: some View {
        if model.isWorktree {
            Image(benchSymbol: "arrow.triangle.branch")
                .font(.ui(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .branchLineEnd(model.lineEnd)
        } else {
            Group {
                switch model.icon {
                case .local(let project, let image):
                    ProjectIcon(project: project, image: image, size: compact ? 18 : 28)
                case .remote(let project, let icon):
                    CompanionProjectIcon(project: project, icon: icon, size: compact ? 18 : 28)
                }
            }
            .modifier(LandingNudge(landings: model.landings))
            .branchLineEnd(model.lineEnd)
        }
    }

    private var nameLine: some View {
        // The Mac pill sits 5pt from the name, the phone bell 4pt.
        let ticket = compact ? model.ticket : nil
        return HStack(spacing: model.macName == nil && ticket == nil ? 4 : 5) {
            // The name keeps its bold width, so the bell and the pill
            // beside it hold still when the row is selected.
            SteadyWeightText(text: model.name, size: compact ? 12 : 13, weight: isSelected ? .semibold : compact ? .regular : .medium)
                .foregroundStyle(Color.primary.opacity(isSelected ? 1 : compact ? 0.78 : 0.85))
                .lineLimit(1)
                // A worktree's name is a title or a branch, and says the
                // most at its start. A folder's can differ only at its end.
                .truncationMode(model.isWorktree ? .tail : .middle)
                // The name keeps its room next to the pill, which truncates instead.
                .layoutPriority(model.macName == nil && ticket == nil ? 0 : 1)
                .help(model.nameHelp ?? model.name)
            if model.isWindowed {
                Image(benchSymbol: "macwindow.on.rectangle")
                    .font(.ui(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help("In a window of its own. Click to go to it")
                    .accessibilityLabel("In a window of its own")
            }
            if model.notifiesPhone {
                Image(benchSymbol: "bell.fill")
                    .font(.ui(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.Status.attention)
                    .help("Sending notifications to your iPhone")
                    .accessibilityLabel("Sending notifications to your iPhone")
            }
            if let macName = model.macName {
                MacNamePill(name: macName)
            }
            if let ticket {
                TicketPill(ticket: ticket, service: model.ticketService, open: actions.openTicket)
            }
            if let fold = model.fold {
                WorktreeFoldButton(fold: fold, toggle: actions.toggleFold)
            }
        }
    }

    /// The ticket's pill for the line under the name. A compact row has
    /// no such line: its pill follows the name.
    private var detailPill: TicketPill? {
        guard !compact, let ticket = model.ticket else { return nil }
        return TicketPill(ticket: ticket, service: model.ticketService, open: actions.openTicket)
    }

    /// A line of the detail, led by the ticket's pill when the row has one.
    @ViewBuilder
    private func pillLine<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if let pill = detailPill {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                // Taller than the text beside it by its own padding,
                // which mustn't make the row taller than one without.
                pill.padding(.vertical, -TicketPill.padding)
                content()
            }
        } else {
            content()
        }
    }

    /// The tab `detail` describes in full, so it doesn't get a line too.
    /// Follows the same order as `detail`.
    private func describedTabID(standard: Bool) -> UUID? {
        if let timer = model.timer { return timer.tabID }
        if model.activity == .done, let finished = model.finished { return finished.tabID }
        if model.notice != nil || compact || model.editedFrom != nil { return nil }
        return standard ? model.lastFinish?.tabID : nil
    }

    /// The lines under the name, by what matters most: work under way, a
    /// turn that finished unseen, a note, then a quiet row's status.
    @ViewBuilder
    private func detail(standard: Bool) -> some View {
        if let timer = model.timer {
            // Steps done shows on a row that's busy with a checklist.
            let checklist = model.checklist
            if standard, let task = model.task {
                Text(task)
                    .font(.ui(size: 11, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(task)
            }
            pillLine {
                ActiveTimerLine(since: timer.since,
                                action: model.activity == .waiting ? nil : (checklist?.current?.label ?? timer.action),
                                activity: CompanionSnapshots.kind(model.activity),
                                lines: standard ? 2 : 1)
            }
            if standard {
                // Only what's under way: past tool calls cut to a few words
                // said little, and moved the row on every call. The chat
                // has every step in full.
                if model.activity == .waiting, let waiting = model.waiting {
                    WaitingDetail(prompt: waiting, allow: actions.allow, deny: actions.deny)
                }
            }
            if let checklist {
                ChecklistStepsBar(items: checklist, activity: CompanionSnapshots.kind(model.activity))
                    .padding(.top, 4)
                    .padding(.bottom, 1)
            }
        } else if model.activity == .done, let finished = model.finished {
            if standard {
                FinishedDetail(recap: finished.recap, at: finished.at, changes: finished.changes, lines: 3, pill: detailPill)
            } else {
                PillParagraph(pill: detailPill, text: finished.recap, lines: 2)
                    .font(.ui(size: 11))
                    .foregroundStyle(.secondary)
                    .help(finished.recap)
            }
        } else if let notice = model.notice {
            pillLine {
            switch notice {
            case .stoppedByRestart:
                HStack(spacing: 4) {
                    Image(benchSymbol: "arrow.clockwise.circle.fill")
                        .font(.ui(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text("Stopped by the restart")
                        .lineLimit(1)
                }
                .font(.ui(size: 11))
                .foregroundStyle(.secondary)
            case .leftovers(let summary):
                HStack(spacing: 6) {
                    Text(summary)
                        .lineLimit(1)
                        .help(summary)
                    Button("Clean Up", action: actions.cleanUp)
                        .buttonStyle(.link)
                }
                .font(.ui(size: 11))
                .foregroundStyle(.secondary)
            }
            }
        } else if !compact {
            // The pill leads whichever line comes first, or stands alone.
            let hasFirst = model.editedFrom != nil || (standard && model.lastFinish != nil)
            if let from = model.editedFrom {
                pillLine { EditedFromLine(from: from) }
            } else if standard, let finish = model.lastFinish {
                FinishedDetail(recap: finish.recap, at: finish.at, changes: [], lines: 2, pill: detailPill)
            }
            if let status = model.status {
                Group {
                    if hasFirst {
                        RowStatusLine(status: status, lines: standard ? 2 : 1)
                    } else {
                        pillLine { RowStatusLine(status: status, lines: standard ? 2 : 1) }
                    }
                }
                .padding(.top, standard ? 2 : 0)
            } else if !hasFirst, let pill = detailPill {
                pill
            }
        }
    }
}

/// The branch a project is on, under its name, when it isn't the default:
/// in a pill, so it stands out from the lines about what's going on.
struct BranchPill: View {
    let branch: String

    var body: some View {
        HStack(spacing: 4) {
            Image(benchSymbol: "arrow.triangle.branch")
                .font(.ui(size: 9.5, weight: .bold))
            Text(verbatim: branch)
                .font(.ui(size: Theme.TypeScale.meta, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(Color.primary.opacity(0.9))
        .padding(.leading, 6)
        .padding(.trailing, 7)
        .padding(.vertical, 2)
        .background(Color.primary.opacity(0.10), in: Capsule())
        .help("On \(branch)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("On branch \(branch)")
    }
}

/// A few lines of text that start after the ticket's pill and wrap under
/// it, so the pill costs the first line some room and the rest none.
struct PillParagraph: View {
    let pill: TicketPill?
    let text: String
    let lines: Int

    var body: some View {
        if let pill {
            // Clear text the pill's width holds its place in the first line.
            let room = Text(verbatim: pill.ticket)
                .font(.ui(size: Theme.TypeScale.meta, weight: .semibold))
                .foregroundStyle(.clear)
            let gap = Text(verbatim: " ").kerning(TicketPill.inset * 2 + 2)
            Text("\(room)\(gap)\(Text(verbatim: text))")
                .lineLimit(lines)
                .overlay(alignment: .topLeading) { pill.offset(y: -1.5) }
        } else {
            Text(text).lineLimit(lines)
        }
    }
}

/// Under a card for a project with several Claude tabs: a line for each
/// tab the card doesn't already describe, with its mark, what it's about,
/// and what it's up to.
struct OtherTabsList: View {
    let lines: [TabLine]
    /// More than this and the rest are counted, not listed.
    static let limit = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(lines.prefix(Self.limit)) { line in
                HStack(spacing: 5) {
                    ZStack {
                        if line.activity == .idle {
                            Circle().strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1)
                                .frame(width: 6, height: 6)
                        } else {
                            ActivityIndicator(activity: line.activity, size: 8)
                        }
                    }
                    .frame(width: 9)
                    Text(line.label)
                        .foregroundStyle(.primary.opacity(0.8))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(line.state)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .help(line.detail.map { "\(line.label)\n\n\($0)" } ?? line.label)
            }
            if lines.count > Self.limit {
                let more = lines.count - Self.limit
                Text(more == 1 ? "1 more tab" : "\(more) more tabs")
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 14)
            }
        }
        .font(.ui(size: 11))
    }
}

/// "Edited from QuickReads Chrome": Claude in another project changed
/// files here.
private struct EditedFromLine: View {
    let from: SidebarRowModel.EditedFrom

    var body: some View {
        HStack(spacing: 4) {
            Image(benchSymbol: "arrow.turn.down.right")
                .font(.ui(size: 9, weight: .semibold))
                .foregroundStyle(from.isLive ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
            Text(from.isLive ? "Editing from \(from.name)" : "Edited from \(from.name)")
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.ui(size: 11))
        .foregroundStyle(.secondary)
        .help(from.isLive ? "The agent in \(from.name) is changing files here" : "The agent in \(from.name) changed files here since you last looked")
    }
}

/// Edits the name in place, like renaming in Finder. Return or clicking
/// away saves it, Escape keeps the old one, and an empty name goes back
/// to the folder's.
private struct SidebarRowNameField: View {
    let rename: SidebarRowModel.Rename
    let finish: (String?) -> Void
    @State private var draftName = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        TextField(rename.placeholder, text: $draftName)
            .textFieldStyle(.plain)
            .font(.ui(size: 13, weight: .semibold))
            .focused($nameFocused)
            .onAppear {
                draftName = rename.name
                nameFocused = true
            }
            .onSubmit { finish(draftName) }
            .onExitCommand { finish(nil) }
            .onChange(of: nameFocused) { _, focused in
                if !focused { finish(draftName) }
            }
    }
}

/// A row's surface and selection border. Pinned and Active rows (`isCard`)
/// lift onto a soft card when selected or busy so active work stands out,
/// while idle unselected rows stay quiet and borderless until hovered or
/// picked. Recent and Inactive rows stay flat on the sidebar canvas as well.
/// The selected row steps forward with a flush 2pt accent border and a soft
/// lift shadow so it stands out immediately even among several colored cards.
struct SidebarRowChrome: ViewModifier {
    let activity: TabActivity
    let isSelected: Bool
    let isHovering: Bool
    /// The pointer is down on the row.
    var isPressed = false
    /// True for Pinned, Active and custom group rows; false for Recent,
    /// Inactive and Ungrouped, which use the compact row radius.
    var isCard = true
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let radius = isCard ? Theme.Radius.card : Theme.Radius.row
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background { surface(shape, radius: radius) }
            .overlay { SelectionRing(isOn: isSelected, cornerRadius: radius) }
            .animation(.easeOut(duration: 0.15), value: isSelected)
            .animation(SidebarMotion.rowChange, value: activity)
            .contentShape(shape)
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .pressAnimation(isPressed)
    }

    private var sidebarBase: Color {
        let theme = TerminalTheme.shared
        if theme.colorScheme == colorScheme, let panel = theme.panel { return panel }
        return Color(nsColor: .windowBackgroundColor)
    }

    @ViewBuilder
    private func surface(_ shape: RoundedRectangle, radius: CGFloat) -> some View {
        let dark = colorScheme == .dark
        let showsCard = isCard && (isSelected || activity != .idle)
        ZStack {
            if showsCard {
                // Solid base in the sidebar's color so the shadow falls only outside
                // the card and tinted activity faces stay opaque and luminous.
                shape.fill(sidebarBase)
                    .shadow(color: .black.opacity(cardShadowOpacity(dark: dark)),
                            radius: isSelected ? 5 : 2.5,
                            y: isSelected ? 2 : 1)
                shape.fill(Color.white.opacity(cardFaceOpacity(dark: dark)))
            } else if isSelected {
                shape.fill(sidebarBase)
                    .shadow(color: .black.opacity(dark ? 0.28 : 0.11), radius: 4, y: 1.5)
                shape.fill(Color.white.opacity(dark ? 0.095 : 0.90))
            } else {
                shape.fill(isPressed ? Theme.Fill.pressed : Color.primary.opacity(isHovering ? 0.05 : 0))
            }
            // Kept in one stable slot across states so finish flashes and sweeps
            // never lose their @State when a row transitions to or from idle.
            ActivityBackground(activity: activity, cornerRadius: radius, showsOutline: false)
            if showsCard && !isSelected, let edge = activityEdgeColor {
                shape.strokeBorder(edge.opacity(dark ? 0.30 : 0.34), lineWidth: 1)
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.08 : 0.55), .white.opacity(0)],
                                                  startPoint: .top, endPoint: .center), lineWidth: 1)
            }
        }
    }

    private func cardFaceOpacity(dark: Bool) -> Double {
        if dark {
            if isSelected { return activity == .idle ? 0.095 : 0.06 }
            if isPressed { return 0.075 }
            if isHovering { return 0.065 }
            return 0.045
        } else {
            if isSelected { return activity == .idle ? 0.92 : 0.72 }
            if isPressed { return 0.50 }
            if isHovering { return 0.74 }
            return 0.60
        }
    }

    private func cardShadowOpacity(dark: Bool) -> Double {
        if isSelected { return dark ? 0.34 : 0.14 }
        return dark ? 0.14 : 0.06
    }

    private var activityEdgeColor: Color? {
        switch activity {
        case .working: ActivityBackground.working
        case .remoteWorking: ActivityBackground.remote
        case .waiting: ActivityBackground.waiting
        case .done: ActivityBackground.done
        case .attention: ActivityBackground.attention
        case .idle: nil
        }
    }
}

/// The selected row's border in the sidebar lists: a crisp 2pt accent stroke
/// flush with the row or card edge so the active project is unmistakable.
struct SelectionRing: View {
    let isOn: Bool
    var cornerRadius: CGFloat = Theme.Radius.row
    static let radius: CGFloat = Theme.Radius.row
    static let width: CGFloat = 2

    var body: some View {
        if isOn {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Theme.accent, lineWidth: Self.width)
                .transition(.opacity)
        }
    }
}
