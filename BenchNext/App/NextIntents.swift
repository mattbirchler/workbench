import AppIntents
import BenchKit
import SwiftUI

/// Opens Brain Dump with what you said or typed.
struct StartTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a Task"
    static let description = IntentDescription("Starts a new task in Workbench on your Mac.")
    static let openAppWhenRun = true

    @Parameter(title: "Task", requestValueDialog: "What should Claude work on?")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult {
        AppDelegate.router?.brainDump = Router.BrainDumpRequest(text: text)
        return .result()
    }
}

/// Says what's waiting on you, without opening the app.
struct NeedsMeIntent: AppIntent {
    static let title: LocalizedStringResource = "What Needs Me"
    static let description = IntentDescription("Tells you which sessions are waiting on you.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = AppDelegate.model, !model.macs.isEmpty else {
            return .result(dialog: "Workbench isn't paired with a Mac yet.")
        }
        await NotificationActions.refresh()
        let waiting = model.allSessions.filter { $0.session.activity == .waiting }
        let working = model.allSessions.filter { $0.session.activity == .working }.count
        if waiting.isEmpty {
            return .result(dialog: working == 0 ? "Nothing needs you right now." : "Nothing needs you. \(working) working.")
        }
        let names = waiting.prefix(3).map(\.project.name).joined(separator: ", ")
        return .result(dialog: waiting.count == 1 ? "\(names) needs you." : "\(waiting.count) sessions need you: \(names).")
    }
}

struct NextShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartTaskIntent(), phrases: ["Start a task in \(.applicationName)", "New \(.applicationName) task"],
                    shortTitle: "Start a Task", systemImageName: "plus.bubble")
        AppShortcut(intent: NeedsMeIntent(), phrases: ["What needs me in \(.applicationName)", "Check \(.applicationName)"],
                    shortTitle: "What Needs Me", systemImageName: "exclamationmark.bubble")
    }
}
