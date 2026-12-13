import BenchKit
import SwiftUI

/// Says how old the list is when a Mac can't be reached.
struct StaleBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.companionPalette) private var palette

    var body: some View {
        let unreachable = model.macs.filter { !$0.isConnected }
        if !unreachable.isEmpty {
            ForEach(unreachable) { mac in
                HStack(spacing: 10) {
                    if case .connecting = mac.state {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: needsPairing(mac) ? "exclamationmark.triangle.fill" : "moon.zzz.fill")
                            .foregroundStyle(needsPairing(mac) ? DK.error : palette.inkMuted)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(mac)).font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink)
                        Text(detail(mac)).font(.caption).foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                }
                .padding(12)
                .background(palette.raised, in: RoundedRectangle(cornerRadius: DK.Radius.control, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func needsPairing(_ mac: MacState) -> Bool {
        if case .needsPairing = mac.state { true } else { false }
    }

    private func title(_ mac: MacState) -> String {
        switch mac.state {
        case .connecting: "Connecting to \(mac.name)"
        case .needsPairing: "\(mac.name) needs pairing again"
        default: "Can't reach \(mac.name)"
        }
    }

    private func detail(_ mac: MacState) -> String {
        if case .needsPairing(let reason) = mac.state { return reason }
        guard let updated = mac.updated else { return "Nothing saved from it yet." }
        return "Showing what it was doing " + updated.formatted(.relative(presentation: .named)) + ". Anything you send goes when it's back."
    }
}

/// A session in a list: its state, what it's doing, and where it is.
struct SessionRow: View {
    let ref: SessionRef
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette

    var body: some View {
        Button {
            router.open(.session(mac: ref.mac, id: ref.session.id))
        } label: {
            HStack(alignment: .top, spacing: 12) {
                StateDot(activity: ref.session.activity).padding(.top, 6)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(ref.session.title).font(.body.weight(.semibold)).foregroundStyle(palette.ink).lineLimit(1)
                        Spacer(minLength: 8)
                        if let since = ref.session.since, ref.session.activity == .working {
                            Elapsed(since: since).font(.caption).foregroundStyle(palette.inkMuted)
                        } else if let at = ref.session.stoppedAt {
                            Text(at, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                                .font(.caption).foregroundStyle(palette.inkMuted)
                        }
                    }
                    Text(detail).font(.subheadline).foregroundStyle(palette.inkMuted).lineLimit(2)
                    Text(place).font(.caption).foregroundStyle(palette.inkMuted.opacity(0.8)).lineLimit(1)
                }
            }
            .padding(14)
            .cardPlate(DK.Radius.card)
            .overlay(RoundedRectangle(cornerRadius: DK.Radius.card, style: .continuous).strokeBorder(palette.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(ref.session.title), \(CompanionPalette.label(for: ref.session.activity)), \(detail), \(place)")
    }

    private var detail: String {
        let session = ref.session
        switch session.activity {
        case .working, .remoteWorking: return session.action ?? session.prompt ?? "Working"
        case .done: return session.summary ?? "Finished"
        case .waiting, .attention: return session.question ?? "Needs you"
        case .idle: return session.summary ?? session.prompt ?? "Idle"
        }
    }

    private var place: String {
        model.macs.count > 1 ? "\(ref.project.name) on \(ref.macName)" : ref.project.name
    }
}

/// Answers a request where it's listed: Allow and Deny, a simple
/// question's choices, or Open for anything that needs the whole screen.
struct QuickAnswers: View {
    let ref: SessionRef
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.companionPalette) private var palette

    // A size down from a page's main button: these sit inside a list row.
    private var secondary: BenchButtonStyle { .bench(.secondary, .large, scale: 1.3, fullWidth: true) }

    var body: some View {
        let session = ref.session
        if let delivery = lastDelivery {
            DeliveryLine(delivery: delivery)
        } else if session.isAllowOrDeny, let request = session.requestID {
            // The Mac's order: Allow first, in the waiting color.
            HStack(spacing: 10) {
                Button("Allow") { answer(true, request) }.buttonStyle(.bench(.answer, .large, scale: 1.3, fullWidth: true))
                Button("Deny") { answer(false, request) }.buttonStyle(secondary)
            }
        } else if let question = session.questions?.first, session.questions?.count == 1, !question.multiSelect,
                  let request = session.requestID, question.options.count <= 4 {
            // Quick answers for a single, simple question.
            VStack(spacing: 8) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                    Button(option.label) {
                        model.mac(ref.mac)?.perform(.answerQuestions(sessionID: session.id, requestID: request,
                                                                     answers: [CompanionAnswer(selected: [index])]), chat: session.id)
                        Haptics.tap()
                    }
                    .buttonStyle(secondary)
                }
            }
        } else {
            Button("Open") {
                router.select(.session(mac: ref.mac, id: session.id))
            }
            .buttonStyle(secondary)
        }
    }

    /// The answer sent for this request, while it's on its way.
    private var lastDelivery: Delivery? {
        guard let mac = model.mac(ref.mac) else { return nil }
        return mac.deliveries(in: ref.session.id).last { $0.text == nil && Date.now.timeIntervalSince($0.created) < 30 && $0.state != .applied }
    }

    private func answer(_ allow: Bool, _ request: String) {
        model.mac(ref.mac)?.perform(.answer(sessionID: ref.session.id, requestID: request, allow: allow), chat: ref.session.id)
        Haptics.tap()
    }
}

/// Where a sent action stands.
struct DeliveryLine: View {
    let delivery: Delivery
    @Environment(\.companionPalette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            switch delivery.state {
            case .waiting:
                Image(systemName: "clock")
                Text("Waiting for your Mac. It goes as soon as it's back.")
            case .sent:
                ProgressView().controlSize(.mini)
                Text("Sending")
            case .applied:
                Image(systemName: "checkmark")
                Text("Done")
            case .refused(let reason), .stale(let reason):
                Image(systemName: "exclamationmark.circle").foregroundStyle(DK.error)
                Text(reason)
            }
        }
        .font(.footnote)
        .foregroundStyle(palette.inkMuted)
    }
}
