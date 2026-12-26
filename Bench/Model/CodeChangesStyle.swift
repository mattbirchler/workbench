import Foundation

/// How much of the code itself shows while agents work. Detailed leads
/// with the changed files and their lines; Summary leads with what got
/// done and how much changed, with the files a click away.
enum CodeChangesStyle: String {
    case detailed, summary

    static let key = "codeChangesStyle"
    /// What a new install gets.
    static let standard = CodeChangesStyle.summary

    /// Set while someone who had Workbench before Summary still has to be
    /// asked which one they want. Stays set until they answer, so quitting
    /// with the question open only puts it off.
    static let askKey = "asksCodeChangesStyle"

    /// At launch, for anyone who hasn't picked a style: a new install gets
    /// Summary, and someone who has used Workbench keeps Detailed, the
    /// panel they know, until they've been asked. Having finished the
    /// welcome is what tells the two apart. Writing the style down here
    /// means a new install is never asked later.
    static func settle(in defaults: UserDefaults = .standard) {
        guard defaults.string(forKey: key).flatMap(CodeChangesStyle.init) == nil else { return }
        if defaults.bool(forKey: SetupCheck.seenKey) {
            defaults.set(detailed.rawValue, forKey: key)
            defaults.set(true, forKey: askKey)
        } else {
            defaults.set(standard.rawValue, forKey: key)
        }
    }

    /// Whether to ask at this launch.
    static func shouldAsk(in defaults: UserDefaults = .standard) -> Bool {
        #if DEBUG
        // BENCH_ASK_CODE_CHANGES=1 asks whatever was answered before.
        if ProcessInfo.processInfo.environment["BENCH_ASK_CODE_CHANGES"] != nil { return true }
        #endif
        return defaults.bool(forKey: askKey)
    }

    /// Takes the answer, so it isn't asked again.
    static func answer(_ style: CodeChangesStyle, in defaults: UserDefaults = .standard) {
        defaults.set(style.rawValue, forKey: key)
        defaults.removeObject(forKey: askKey)
    }
}
