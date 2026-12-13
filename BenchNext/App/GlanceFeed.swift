import ActivityKit
import BenchKit
import SwiftUI
import WidgetKit

/// Keeps the widgets and the Live Activity in step with every Mac. They
/// can't reach a Mac themselves, so this is all they know.
@MainActor
enum GlanceFeed {
    private static var savedStatus: WidgetSnapshot?
    private static var savedGlance: GlanceSnapshot?
    private static var lastReload = Date.distantPast

    /// What the Lock Screen may show: "projects" (the default), "sessions"
    /// or "nothing".
    static var lockScreenDetail: String { UserDefaults.standard.string(forKey: "next.lockScreenDetail") ?? "projects" }

    /// A short string that changes whenever the widgets would, for
    /// `onChange`.
    static func signature(_ model: AppModel) -> String {
        model.allSessions.map { "\($0.id)\($0.session.activity.rawValue)\($0.session.requestID ?? "")" }.joined()
    }

    static func update(_ model: AppModel, force: Bool = false) {
        var shows = !model.isDemo
        #if DEBUG
        if ProcessInfo.processInfo.environment["BENCH_DEMO_GLANCE"] == "1" { shows = true }
        #endif
        guard shows else { return }
        let detail = lockScreenDetail
        let projects = model.macs.flatMap(\.snapshot.projects)
        var state = DashboardActivity.state(for: projects)
        switch detail {
        case "nothing":
            state.more += state.rows.count
            state.rows = []
        case "sessions":
            break
        default:
            state.rows = state.rows.map { row in
                var row = row
                row.text = row.kind == .waiting ? "Needs you" : row.kind == .done ? "Done" : "Working"
                return row
            }
        }
        let macName = model.macs.count == 1 ? model.macs[0].name : "Your Macs"
        let status = WidgetSnapshot(macName: macName, state: state)

        let waiting = model.allSessions.filter { $0.session.activity == .waiting }
        let glance = GlanceSnapshot(items: waiting.map { ref in
            GlanceItem(mac: ref.mac, session: ref.id, project: ref.project.name,
                       title: detail == "projects" ? ref.project.name : ref.session.title,
                       text: detail == "sessions" ? (ref.session.command ?? ref.session.question ?? ref.session.title)
                                                  : (ref.session.isAllowOrDeny ? "Wants to run a command" : "Has a question"),
                       requestID: ref.session.requestID, allowOrDeny: ref.session.isAllowOrDeny, since: ref.session.since)
        }, working: model.allSessions.filter { $0.session.activity == .working }.count)

        let changed = force || savedStatus.map { !$0.shows(sameAs: status) } ?? true
            || savedGlance.map { $0.items != glance.items || $0.working != glance.working } ?? true
        updateActivity(macName: macName, state: state)
        guard changed else { return }
        savedStatus = status
        savedGlance = glance
        WidgetSnapshot.save(status)
        GlanceSnapshot.save(glance)
        if force || Date.now.timeIntervalSince(lastReload) > 5 || glance.items.count != (savedGlance?.items.count ?? -1) {
            lastReload = .now
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    static func clear() {
        savedStatus = nil
        savedGlance = nil
        WidgetSnapshot.save(nil)
        GlanceSnapshot.save(nil)
        WidgetCenter.shared.reloadAllTimelines()
        Task { for activity in Activity<DashboardAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) } }
    }

    // MARK: Live Activity

    /// Shows the roster while anything is working or waiting, and ends it
    /// a little after everything settles. It updates while the app runs;
    /// updates while it's closed need the push service.
    private static func updateActivity(macName: String, state: DashboardAttributes.ContentState) {
        let busy = state.working > 0 || state.waiting > 0
        // Switched off in Settings: end one that's up, and start none.
        if UserDefaults.standard.object(forKey: "next.liveActivity") as? Bool == false {
            if !Activity<DashboardAttributes>.activities.isEmpty {
                Task.detached {
                    for activity in Activity<DashboardAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
                }
            }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: state, staleDate: .now.addingTimeInterval(DashboardActivity.staleAfter))
        if !Activity<DashboardAttributes>.activities.isEmpty {
            let keep = busy || state.done > 0
            Task.detached {
                guard let activity = Activity<DashboardAttributes>.activities.first else { return }
                if keep {
                    await activity.update(content)
                } else {
                    await activity.end(content, dismissalPolicy: .after(.now.addingTimeInterval(60)))
                }
            }
        } else if busy, UIApplication.shared.applicationState != .background {
            // Refused when the app isn't in front, which is fine: the next
            // change while it is will try again.
            _ = try? Activity.request(attributes: DashboardAttributes(macName: macName), content: content, pushType: nil)
        }
    }
}
