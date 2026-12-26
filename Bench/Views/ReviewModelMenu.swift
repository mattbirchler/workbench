import AppKit
import BenchKit
import SwiftUI

/// Picks the agent and model that write a kind of pull request review
/// (`ReviewModels`): Workbench's own pick, or any model of any agent you
/// have. The choice is for the next review, in every project.
struct ReviewModelMenu: View {
    let kind: ReviewModels.Kind
    @AppStorage private var saved: String

    init(kind: ReviewModels.Kind) {
        self.kind = kind
        _saved = AppStorage(wrappedValue: "", kind.key)
    }

    var body: some View {
        let candidates = ReviewModels.candidates(for: kind)
        let automatic = ReviewModels.reviewer(for: kind, saved: nil, candidates: candidates, automatic: Agents.backgroundAgent)
        let current = ReviewModels.reviewer(for: kind, saved: saved, candidates: candidates, automatic: Agents.backgroundAgent)
        // A choice that's gone reads as Workbench's pick, which is what runs.
        let selection = Binding(get: { current.isChosen ? saved : "" }, set: { saved = $0 })
        Menu {
            Picker("Model", selection: selection) {
                Text("Automatic (\(Self.label(automatic)))").tag("")
                ForEach(candidates, id: \.agent) { candidate in
                    Section(candidate.name) {
                        ForEach(candidate.models) { model in
                            Text(model.name).tag(ReviewModels.value(agent: candidate.agent, model: model.alias))
                        }
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text("With \(Self.label(current))")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .font(Theme.TypeScale.font(Theme.TypeScale.bodySmall))
        .foregroundStyle(.secondary)
        .help(kind == .basic ? "The model that writes the next basic review" : "The model that writes the next deep review")
        .accessibilityLabel(kind == .basic ? "Basic review model" : "Deep review model")
        .accessibilityValue(Self.label(current))
    }

    /// "Claude Fable", or "Claude's quick model" with no model named.
    static func label(_ reviewer: ReviewModels.Reviewer) -> String {
        reviewer.model == nil ? "\(reviewer.name)'s quick model" : reviewer.name
    }
}

/// Hears the 1 and 2 keys for a page with nothing to type into. It takes
/// the keyboard when the page comes up, and gives the keys to `press`
/// only while it still has it, so typing somewhere else never starts
/// anything.
struct ReviewKeys: NSViewRepresentable {
    /// False for a tab that isn't the one with the keyboard, like the
    /// other side of a split.
    var isOn = true
    let press: (Int) -> Void

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) {
        view.press = press
        let turnedOn = isOn && !view.isOn
        view.isOn = isOn
        if turnedOn { view.takeKeys() }
    }

    /// 1 or 2 for those keys on their own, nil for anything else.
    static func number(characters: String?, modifiers: NSEvent.ModifierFlags) -> Int? {
        guard modifiers.intersection([.command, .control, .option]).isEmpty else { return nil }
        switch characters {
        case "1": return 1
        case "2": return 2
        default: return nil
        }
    }

    final class KeyView: NSView {
        var press: (Int) -> Void = { _ in }
        var isOn = false

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            takeKeys()
        }

        func takeKeys() {
            // Once the window has settled on who has the keyboard.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isOn, let window = self.window, window.firstResponder !== self else { return }
                window.makeFirstResponder(self)
            }
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            super.mouseDown(with: event)
        }

        override func keyDown(with event: NSEvent) {
            guard isOn, let number = ReviewKeys.number(characters: event.charactersIgnoringModifiers, modifiers: event.modifierFlags) else {
                return super.keyDown(with: event)
            }
            press(number)
        }
    }
}
