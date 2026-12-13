import BenchKit
import SwiftUI

/// One session: the conversation, what it's doing, and whatever it needs
/// from you in the message box's place.
struct SessionScreen: View {
    let mac: MacState
    let sessionID: UUID
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var chat: ChatState?
    @State private var shown: ShownPicture?
    @State private var replyingInstead = false
    /// The message box's draft, kept here so the conversation can hand
    /// text back to it.
    @State private var box = ComposerModel()
    /// Replies that didn't go and were put back in the box or removed.
    @State private var dismissed = DismissedReplies.load()

    /// The corner radius of the message box and the cards above it.
    static let dockRadius: CGFloat = 18

    var body: some View {
        Group {
            if let (session, project) = mac.session(sessionID) {
                content(session, project)
            } else {
                EmptyMessage(symbol: "bubble.left.and.exclamationmark.bubble.right", title: "This session is closed",
                             detail: "It was closed on the Mac. Its conversation is in Past Sessions.")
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
        // The navigation title and the ⋯ menu: see SessionChrome.swift.
        .modifier(SessionChrome(mac: mac, session: session, project: project))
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
            guard let text = delivery.text, !dismissed.contains(delivery.id) else { return false }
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
            ForEach(sent) { delivery in
                // One the Mac refused, or that answered something that had
                // changed: offer the words back, or to drop it.
                PendingReply(delivery: delivery, edit: {
                    if let text = delivery.text { box.putBack(text) }
                    replyingInstead = true
                    dismiss(delivery)
                }, remove: { dismiss(delivery) })
            }
            if let side {
                SideQuestionCard(question: side, maxHeight: 260) {
                    mac.perform(.dismissSideQuestion(sessionID: sessionID, id: side.id))
                    mac.sideQuestions[sessionID] = nil
                }
            }
        }.environment(\.companionPalette, palette))
    }

    private func dismiss(_ delivery: Delivery) {
        dismissed.insert(delivery.id)
        DismissedReplies.save(dismissed)
        Haptics.tap()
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
            PermissionCard(session: session, mac: mac, request: request) {
                box.focusOnAppear = true
                replyingInstead = true
            }
        } else {
            Composer(mac: mac, session: session, project: project, box: box)
                .onDisappear { replyingInstead = false }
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

/// A reply on its way, until the conversation shows it, in the bubble
/// your messages have. One that didn't go says why, with Edit to put its
/// words back in the message box and Remove to drop it.
private struct PendingReply: View {
    let delivery: Delivery
    let edit: () -> Void
    let remove: () -> Void
    @Environment(\.companionPalette) private var palette

    private var failed: Bool {
        switch delivery.state {
        case .refused, .stale: true
        default: false
        }
    }

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20, bottomTrailingRadius: 6,
                                           topTrailingRadius: 20, style: .continuous)
        VStack(alignment: .trailing, spacing: 4) {
            Text(delivery.text ?? "")
                .padding(.horizontal, 14).padding(.vertical, 10)
                .foregroundStyle(failed ? palette.inkMuted : palette.ink)
                .background(palette.accent.opacity(failed ? 0.07 : 0.16), in: shape)
                .overlay { if failed { shape.strokeBorder(DK.error.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) } }
                .opacity(delivery.state == .applied || failed ? 1 : 0.7)
                .padding(.leading, 48)
            DeliveryLine(delivery: delivery)
                .multilineTextAlignment(.trailing)
            if failed {
                HStack(spacing: 4) {
                    Button("Edit", action: edit)
                        .fontWeight(.semibold)
                        .frame(minWidth: 44, minHeight: 36)
                        .contentShape(Rectangle())
                        .accessibilityHint("Puts this message back in the message box")
                    Button("Remove", action: remove)
                        .frame(minWidth: 44, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .font(.footnote)
                .buttonStyle(.borderless)
                .tint(palette.accent)
                .padding(.top, -6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// The replies that didn't go and have been dealt with, remembered so
/// they don't come back the next time the app opens.
private enum DismissedReplies {
    private static let key = "next.dismissedReplies"

    static func load() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func save(_ ids: Set<String>) {
        // Commands are only kept a day, so a short list is plenty.
        UserDefaults.standard.set(Array(ids.suffix(100)), forKey: key)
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
