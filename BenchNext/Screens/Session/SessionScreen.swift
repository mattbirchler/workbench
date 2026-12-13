import BenchKit
import SwiftUI

/// One session: the conversation, what it's doing, and whatever it needs
/// from you in the message box's place.
struct SessionScreen: View {
    let mac: MacState
    let sessionID: UUID
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(AppLock.self) private var lock
    @Environment(\.companionPalette) private var palette
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var chat: ChatState?
    @State private var shown: ShownPicture?
    @State private var replyingInstead = false
    /// The message box's draft, kept here so the conversation can hand
    /// text back to it.
    @State private var box = ComposerModel()

    /// The corner radius of the message box and the cards above it.
    static let dockRadius: CGFloat = 18

    var body: some View {
        Group {
            if let (session, project) = mac.session(sessionID) {
                content(session, project)
            } else {
                EmptyMessage(symbol: "bubble.left.and.exclamationmark.bubble.right", title: "This session is closed",
                             detail: "It was closed on the Mac. Its conversation is in Past sessions.")
            }
        }
        // A comfortable line length on iPad and the inner Duo screen.
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .canvas()
        // On iPad the sidebar stays; on iPhone the tab bar steps aside.
        .toolbar(sizeClass == .compact ? .hidden : .automatic, for: .tabBar)
        .onAppear { chat = mac.open(chat: sessionID) }
        .onDisappear { mac.close(chat: sessionID) }
        .overlay {
            if let shown {
                PictureViewer(shown) { self.shown = nil }
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func content(_ session: CompanionSession, _ project: CompanionProject) -> some View {
        VStack(spacing: 0) {
            if let chat {
                // Queued messages last, and only while the agent is busy: a
                // queue left behind when it quit isn't waiting on anything.
                let busy = Self.isBusy(session)
                let turns = busy ? chat.turns : chat.turns.filter { !$0.isQueued }
                ChatList(turns: turns, liveID: session.activity == .working ? turns.last { !$0.isQueued }?.id : nil,
                         environment: environment(session, project, chat: chat), hasMore: chat.hasMore, anchor: chat.anchor,
                         footer: footer(session, chat: chat),
                         onTop: { mac.loadEarlier(in: sessionID) },
                         onAnchor: { anchor in
                             chat.anchor = anchor
                             mac.database.save(anchor: anchor, in: sessionID)
                         })
                    .overlay {
                        if chat.messages.isEmpty {
                            if mac.isConnected && !chat.isCurrent {
                                ProgressView()
                            } else if chat.isCurrent || !mac.isConnected {
                                EmptyMessage(symbol: "text.bubble", title: mac.isConnected ? "No messages yet" : "Nothing saved yet",
                                             detail: mac.isConnected ? nil : "This conversation loads when \(mac.name) is back.")
                            }
                        }
                    }
            }
        }
        .safeAreaInset(edge: .bottom) {
            // As on the Mac: the checklist or the agents, then whatever the
            // session needs from you, or the message box.
            VStack(spacing: 8) {
                if let items = session.checklist, !items.isEmpty {
                    ChecklistBar(items: items, session: session, agents: session.agents)
                } else if let agents = session.agents, !agents.isEmpty {
                    AgentsBar(agents: agents)
                }
                if session.isCompacting {
                    CompactingBanner()
                        .transition(.opacity)
                }
                bottom(session, project)
            }
            .environment(\.dockCardStyle, Self.dockCards)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .animation(.snappy, value: session.isCompacting)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { SessionTitle(session: session, project: project) }
            ToolbarItem(placement: .topBarTrailing) {
                SessionMenu(mac: mac, session: session, project: project)
            }
        }
        .sensoryFeedback(.warning, trigger: session.activity == .waiting) { old, new in new && !old }
    }

    /// On a turn or waiting on you, so queued messages are still waiting
    /// on something.
    private static func isBusy(_ session: CompanionSession) -> Bool {
        [.working, .remoteWorking, .waiting].contains(session.activity)
    }

    private func environment(_ session: CompanionSession, _ project: CompanionProject, chat: ChatState) -> ChatEnvironment {
        ChatEnvironment(
            palette: palette,
            showPicture: { picture in withAnimation { shown = picture } },
            loadFullImage: { [mac] image in await mac.fullImage(image) },
            openStepFile: { [router, mac] path in router.open(.file(mac: mac.id, project: project.id, path: path)) },
            agentStatuses: Dictionary((session.agents ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }),
            queueActions: queueActions(session, chat: chat),
            turnReview: turnReview(project),
            isBusy: Self.isBusy(session))
    }

    /// Send Now, Edit and Remove for the queued messages, while the agent
    /// is working and the Mac can change its queue.
    private func queueActions(_ session: CompanionSession, chat: ChatState) -> QueueActions? {
        guard mac.features.contains(CompanionFeature.editQueue), session.agentCatalog.has(.queueEditing),
              session.activity == .working else { return nil }
        let queued = chat.turns.filter(\.isQueued)
        guard !queued.isEmpty else { return nil }
        let id = sessionID
        let sendNow: (() -> Void)? = mac.features.contains(CompanionFeature.sendNow)
            ? { [mac] in mac.perform(.sendQueueNow(sessionID: id)); Haptics.tap() } : nil
        return .forQueue(queued, takeBack: { [mac] queued, keep in
            mac.perform(.takeBackQueue(sessionID: id, queued: queued, keep: keep))
        }, sendNow: sendNow) { [box] text in
            box.putBack(text)
        }
    }

    /// A finished turn lists the files it changed. Tapping one opens its
    /// diff, and Review opens the project's changes.
    private func turnReview(_ project: CompanionProject) -> TurnReviewActions? {
        guard project.isGit != false else { return nil }
        return TurnReviewActions(root: project.path) { [mac, router] _, file in
            Self.open(file, in: project, mac: mac, router: router)
        } reviewAll: { [mac, router] _ in
            router.open(.changes(mac: mac.id, project: project.id))
        }
    }

    /// Opens a changed file's diff. The diff screen needs the change as
    /// the project's changes list it, so that list is asked for first when
    /// the phone doesn't have it. A file with nothing left to show (it was
    /// committed since, say) opens the project's changes instead.
    private static func open(_ file: TurnChanges.File, in project: CompanionProject, mac: MacState, router: Router) {
        let path = TurnChanges.shownPath(file.path, root: project.path)
        func change() -> FileChange? {
            guard let snapshot = mac.changes[project.id] else { return nil }
            return (snapshot.unstaged + snapshot.staged + snapshot.againstBase).first { $0.path == path }
        }
        if let change = change() {
            router.open(.diff(mac: mac.id, project: project.id, change: change))
            return
        }
        guard mac.isConnected, mac.changes[project.id] == nil else {
            router.open(.changes(mac: mac.id, project: project.id))
            return
        }
        mac.ask(.watchChanges(projectID: project.id))
        Task {
            for _ in 0..<10 where mac.changes[project.id] == nil {
                try? await Task.sleep(for: .milliseconds(150))
            }
            mac.ask(.unwatchChanges(projectID: project.id))
            if let change = change() {
                router.open(.diff(mac: mac.id, project: project.id, change: change))
            } else {
                router.open(.changes(mac: mac.id, project: project.id))
            }
        }
    }

    /// The cards above the message box share its corners and a thin
    /// border, as the Mac's do, in the phone's own type sizes.
    private static let dockCards = DockCardStyle(
        radius: dockRadius, borderWidth: 1,
        title: .subheadline.weight(.semibold), heading: .body, body: .callout, caption: .caption, action: .body,
        compactActions: false)

    /// Replies sent from here that the conversation doesn't have yet.
    private func footer(_ session: CompanionSession, chat: ChatState) -> AnyView? {
        let sent = mac.deliveries(in: sessionID).filter { delivery in
            guard let text = delivery.text else { return false }
            if case .applied = delivery.state {
                // A command typed for you (a model, compacting) isn't a
                // message: the conversation never shows it.
                if text.hasPrefix("/"), !text.contains("\n") { return false }
                // Shown until the conversation has it.
                return Date.now.timeIntervalSince(delivery.created) < 60 && !chat.messages.suffix(6).contains { $0.role == .user && $0.text == text }
            }
            return true
        }
        let side = mac.sideQuestions[sessionID]
        guard !sent.isEmpty || side != nil else { return nil }
        return AnyView(VStack(alignment: .trailing, spacing: 8) {
            ForEach(sent) { delivery in PendingReply(delivery: delivery) }
            if let side {
                SideQuestionCard(question: side, maxHeight: 260) {
                    mac.perform(.dismissSideQuestion(sessionID: sessionID, id: side.id))
                    mac.sideQuestions[sessionID] = nil
                }
            }
        }.environment(\.companionPalette, palette))
    }

    @ViewBuilder
    private func bottom(_ session: CompanionSession, _ project: CompanionProject) -> some View {
        let request = session.requestID
        let answered = request.flatMap { id in mac.deliveries(in: sessionID).last { $0.text == nil && $0.state != .applied && Date.now.timeIntervalSince($0.created) < 30 } }
        if let answered {
            Card { DeliveryLine(delivery: answered) }
        } else if let questions = session.questions, !questions.isEmpty, let request {
            QuestionCard(questions: questions, plan: PlanText.forApproval(questions, in: chat?.messages ?? []),
                         agentName: session.agentTitle, since: session.since) { answers in
                mac.perform(.answerQuestions(sessionID: sessionID, requestID: request, answers: answers), chat: sessionID)
            }
        } else if session.activity == .waiting, session.isAllowOrDeny, let request, !replyingInstead {
            PermissionCard(session: session, project: project, mac: mac, request: request) { replyingInstead = true }
        } else {
            Composer(mac: mac, session: session, project: project, box: box)
                .onDisappear { replyingInstead = false }
        }
    }
}

/// The title: the project, the session and what it's doing.
private struct SessionTitle: View {
    let session: CompanionSession
    let project: CompanionProject
    @Environment(\.companionPalette) private var palette

    var body: some View {
        VStack(spacing: 1) {
            Text(session.title).font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink).lineLimit(1)
            HStack(spacing: 5) {
                StateDot(activity: session.activity, size: 7)
                Text(status).foregroundStyle(palette.inkMuted).lineLimit(1)
                if let since = session.since, [.working, .remoteWorking, .waiting].contains(session.activity) {
                    ActiveTimer(since: since, activity: session.activity)
                }
                if let tokens = session.contextTokens, let window = session.contextWindow, window > 0 {
                    ContextRing(tokens: tokens, window: window)
                }
            }
            .font(.caption)
        }
        .accessibilityElement(children: .combine)
    }

    private var status: String {
        switch session.activity {
        case .working, .remoteWorking: session.isCompacting ? "Compacting" : (session.action ?? "Working")
        case .waiting, .attention: "Needs you"
        case .done: "Done"
        case .idle: project.name
        }
    }
}

/// How full the context is: a small ring that fills clockwise, warming up
/// to amber and then red as it nears the limit. Matches the Mac's message
/// box. VoiceOver reads the numbers.
struct ContextRing: View {
    let tokens: Int
    let window: Int
    var size: CGFloat = 11
    @Environment(\.companionPalette) private var palette

    var body: some View {
        let fraction = min(1, Double(tokens) / Double(max(1, window)))
        let color = fraction >= 0.85 ? DK.error : fraction >= 0.7 ? palette.waiting : palette.inkMuted
        let line = max(2, size * 0.18)
        ZStack {
            Circle().stroke(palette.inkMuted.opacity(0.25), lineWidth: line)
            // A sliver even when nearly empty, so the ring reads as a meter.
            Circle().trim(from: 0, to: max(0.03, fraction)).stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.3), value: fraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Context \(Int((fraction * 100).rounded())) percent full, \(Self.short(tokens)) of \(Self.short(window)) tokens")
    }

    /// "182k", "1M".
    static func short(_ tokens: Int) -> String {
        if tokens >= 1_000_000 {
            let millions = Double(tokens) / 1_000_000
            return millions == millions.rounded() ? "\(Int(millions))M" : String(format: "%.1fM", millions)
        }
        return tokens >= 1000 ? "\(tokens / 1000)k" : "\(tokens)"
    }
}

/// Claude asks to run something. The answer is bound to this request: if
/// it changes before the answer arrives, the Mac does nothing.
private struct PermissionCard: View {
    let session: CompanionSession
    let project: CompanionProject
    let mac: MacState
    let request: String
    let replyInstead: () -> Void
    @Environment(\.companionPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                StateDot(activity: .waiting)
                Text(session.question ?? "Claude wants to run this").font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink)
                Spacer()
                if let since = session.since { ActiveTimer(since: since, activity: .waiting).font(.footnote) }
            }
            if let command = session.command, !command.isEmpty {
                ScrollView {
                    Text(command).font(.system(.footnote, design: .monospaced)).foregroundStyle(palette.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .background(palette.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            HStack(spacing: 10) {
                Button("Deny") { answer(false) }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.escape, modifiers: [])
                Button("Allow") { answer(true) }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.return, modifiers: [])
            }
            if session.canReply {
                Button("Reply instead", action: replyInstead)
                    .font(.footnote.weight(.medium)).foregroundStyle(palette.inkMuted)
                    .frame(maxWidth: .infinity)
                    .buttonStyle(.plain)
            }
        }
        .padding(16)
        .cardPlate(26)
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(palette.hairline))
        .shadow(color: .black.opacity(0.15), radius: 14, y: 5)
    }

    private func answer(_ allow: Bool) {
        mac.perform(.answer(sessionID: session.id, requestID: request, allow: allow), chat: session.id)
        Haptics.tap()
    }
}

/// A reply on its way, until the conversation shows it.
private struct PendingReply: View {
    let delivery: Delivery
    @Environment(\.companionPalette) private var palette

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(delivery.text ?? "")
                .padding(.horizontal, 14).padding(.vertical, 10)
                .foregroundStyle(palette.ink)
                .background(palette.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .opacity(delivery.state == .applied ? 1 : 0.7)
            DeliveryLine(delivery: delivery)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// Stop, the permission mode, and the rest, from the corner.
private struct SessionMenu: View {
    let mac: MacState
    let session: CompanionSession
    let project: CompanionProject
    @Environment(Router.self) private var router
    @Environment(AppLock.self) private var lock

    var body: some View {
        Menu {
            if session.activity == .working {
                Button(role: .destructive) { mac.perform(.interrupt(sessionID: session.id), chat: session.id) } label: {
                    Label("Stop", systemImage: "stop.circle")
                }
            }
            if project.isGit != false {
                Button { router.open(.changes(mac: mac.id, project: project.id)) } label: { Label("Changes", systemImage: "plusminus") }
            }
            Button { router.open(.files(mac: mac.id, project: project.id)) } label: { Label("Files", systemImage: "folder") }
            Button { router.open(.project(mac: mac.id, id: project.id)) } label: { Label(project.name, systemImage: "square.grid.2x2") }
            Menu {
                ForEach(PermissionMode.allCases, id: \.self) { mode in
                    Button {
                        Task {
                            if mode == .bypass, !(await lock.confirm("Turn on bypass mode")) { return }
                            mac.perform(.setPermissionMode(sessionID: session.id, mode: mode.rawValue), chat: session.id)
                        }
                    } label: {
                        if session.permissionMode == mode.rawValue { Label(mode.name, systemImage: "checkmark") } else { Text(mode.name) }
                    }
                }
            } label: { Label("Permission mode", systemImage: "hand.raised") }
            Button(role: .destructive) {
                mac.perform(.closeSession(projectID: project.id, sessionID: session.id))
            } label: { Label("Close session", systemImage: "xmark") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Session actions")
    }
}

extension MacState {
    /// The whole picture behind a preview, asked for when it's opened.
    func fullImage(_ image: TranscriptImage) async -> TranscriptImage? {
        if let full = images[image.id] { return full }
        ask(.image(imageID: image.id))
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(200))
            if let full = images[image.id] { return full }
        }
        return nil
    }
}
