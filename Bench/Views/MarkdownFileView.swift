import AppKit
import BenchKit
import SwiftUI

/// A Markdown file drawn the way the chat draws Claude's replies, a size
/// up, in a centered column narrow enough to read comfortably.
struct MarkdownFileView: View {
    let text: String
    /// The file's folder, which relative links are resolved against.
    let folder: URL
    /// Opens a linked file that's on disk in a tab.
    let openFile: (URL) -> Void
    /// Whether this tab has the keys, for ⌘F.
    var isFocused = true

    /// About 75 characters of the 15pt body text, wider as ⌘+ grows it.
    static let column: CGFloat = 660

    /// Which files count, how big one can be and how long a section runs
    /// are shared with the phone: see `MarkdownFile`.
    static let renderLimit = MarkdownFile.renderLimit
    static let sectionLength = MarkdownFile.sectionLength
    static let extensions = MarkdownFile.extensions

    static func isMarkdown(_ path: String) -> Bool { MarkdownFile.isMarkdown(path) }

    /// The file cut into sections, kept until the text changes.
    @State private var split = Split()

    private final class Split {
        var text: String?
        var sections: [String] = []
        /// Matches in each section, for the query they were counted for.
        var counted: (text: String, query: String, counts: [Int])?
    }

    /// The find bar, open with ⌘F.
    @State private var finding = false
    @State private var query = ""
    /// The match the bar is on, counted from the top of the file.
    @State private var current = 0
    @FocusState private var queryFocused: Bool

    /// What the text shows marked: nothing unless the bar is open.
    private var find: MarkdownFind? {
        let find = MarkdownFind(query: query)
        return finding && !find.query.isEmpty ? find : nil
    }

    /// How many times the query shows in each section, as drawn.
    private var counts: [Int] {
        guard let find else { return [] }
        if let counted = split.counted, counted.text == text, counted.query == find.query { return counted.counts }
        let counts = sections.map { find.count(in: MarkdownCache.shared.blocks(in: $0)) }
        split.counted = (text, find.query, counts)
        return counts
    }

    private var total: Int { counts.reduce(0, +) }

    private var sections: [String] {
        if split.text != text {
            split.sections = Self.sections(of: text)
            split.text = text
        }
        return split.sections
    }

    /// The scroll view's width, which the column is sized from.
    @State private var available: CGFloat = 0

    /// The column's width in a scroll view this wide: the cap, or less in
    /// a narrow pane. Set outright rather than as a maximum, since a run of
    /// prose keeps the height it measured at its first width when the pane
    /// narrows.
    private static func columnWidth(in available: CGFloat, scale: CGFloat) -> CGFloat {
        max(120, min(column * scale, available - 2 * margin))
    }

    static let margin: CGFloat = 32

    var body: some View {
        VStack(spacing: 0) {
            if finding {
                findBar
                Divider()
            }
            ScrollViewReader { proxy in
                preview
                    .onChange(of: query) { _, _ in
                        current = 0
                        reveal(proxy)
                        saveToFindPasteboard()
                    }
                    .onChange(of: current) { _, _ in reveal(proxy) }
                    // The file changed under the bar and has fewer matches now.
                    .onChange(of: total) { _, total in if current >= total { current = 0 } }
                    .onChange(of: finding) { _, open in if open { reveal(proxy) } }
            }
        }
        .background { shortcuts }
    }

    private var preview: some View {
        let typography = ChatTypography.shared
        let palette = TerminalTheme.shared.chatPalette
        let counts = counts
        let find = find
        return ScrollView {
            // Each section is drawn only as it scrolls into view: the chat's
            // Markdown view lays out everything it's given at once, which
            // stalls on a long file.
            LazyVStack(alignment: .leading, spacing: 8) {
                let width = Self.columnWidth(in: available, scale: typography.scale).rounded()
                ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                    // The extra space a heading gets inside a run of prose.
                    MarkdownText(text: section)
                        .padding(.top, index > 0 && section.hasPrefix("#") ? 4 : 0)
                        // Each section counts the matches in it from its own start.
                        .environment(\.markdownFind, find.map {
                            MarkdownFind(query: $0.query, current: current - counts[..<index].reduce(0, +))
                        })
                        // Drawn afresh when the column's width changes, since a
                        // run of prose doesn't measure itself again for that.
                        .id(Self.sectionID(index, width: width))
                }
            }
            .foregroundStyle(palette.ink)
            .frame(width: Self.columnWidth(in: available, scale: typography.scale), alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.top, 28)
            .padding(.bottom, 48)
            // Nothing until the width is known, rather than a column that
            // asks the window for more room than it has.
            .opacity(available > 0 ? 1 : 0)
        }
        // The column's width comes from the pane, never the other way round.
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
        .environment(\.companionPalette, palette)
        .environment(\.markdownFonts, typography.readingMarkdown)
        .environment(\.openURL, OpenURLAction { open($0) })
    }

    private static func sectionID(_ index: Int, width: CGFloat) -> String { "\(index) \(width)" }

    // MARK: Find

    private var findBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(benchSymbol: "magnifyingglass")
                    .font(.ui(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Find in preview", text: $query)
                    .textFieldStyle(.plain)
                    .font(.ui(size: 12))
                    .focused($queryFocused)
                    .onSubmit { step(forward: true) }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        step(forward: false)
                        return .handled
                    }
                    .onExitCommand(perform: close)
                    .accessibilityLabel("Find in preview")
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .frame(maxWidth: 320)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Color.primary.opacity(0.04)))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(queryFocused ? 0.7 : 0), lineWidth: 1.5)
            }

            if find != nil {
                Text(total == 0 ? "No matches" : "\(current + 1) of \(total)")
                    .font(.ui(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            Spacer(minLength: 0)

            stepButton("chevron.up", help: "Previous match (⇧Return)") { step(forward: false) }
            stepButton("chevron.down", help: "Next match (Return)") { step(forward: true) }
            Button("Done", action: close)
                .buttonStyle(.secondary(.small))
                .help("Close the find bar (Esc)")
        }
        .padding(.horizontal, 10)
        .frame(height: Theme.Layout.paneHeader)
    }

    private func stepButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            BenchIcon(symbol)
                .font(.ui(size: 11, weight: .semibold))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderlessIcon)
        .disabled(total < 2)
        .help(help)
        .accessibilityLabel(help)
    }

    /// ⌘F opens the bar (or picks its text again), ⌘G goes to the next
    /// match. Out of sight: the bar is the control.
    private var shortcuts: some View {
        ZStack {
            Button("Find") { open() }
                .keyboardShortcut("f")
            Button("Find Next") { step(forward: true) }
                .keyboardShortcut("g")
                .disabled(!finding)
        }
        .disabled(!isFocused)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private func open() {
        // Picks up what was last looked for, here or in another app.
        if query.isEmpty, let last = NSPasteboard(name: .find).string(forType: .string) {
            query = MarkdownFind.searchable(last)
        }
        finding = true
        queryFocused = true
    }

    private func close() {
        finding = false
        queryFocused = false
    }

    private func step(forward: Bool) {
        guard total > 0 else { return }
        current = (current + (forward ? 1 : total - 1)) % total
    }

    /// Scrolls the current match into view: to its section, lined up by
    /// how far into the section it is, so it lands on screen even in a
    /// section taller than the pane.
    private func reveal(_ proxy: ScrollViewProxy) {
        guard let find, total > 0 else { return }
        if current >= total { current = 0 }
        var before = 0
        for (index, count) in counts.enumerated() {
            if current < before + count {
                let blocks = MarkdownCache.shared.blocks(in: sections[index])
                let share = find.position(of: current - before, in: blocks) ?? 0
                let width = Self.columnWidth(in: available, scale: ChatTypography.shared.scale).rounded()
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(Self.sectionID(index, width: width), anchor: UnitPoint(x: 0.5, y: share))
                }
                return
            }
            before += count
        }
    }

    /// Shares the query with other find bars, as Mac apps do, so Source
    /// picks it up too.
    private func saveToFindPasteboard() {
        guard !query.isEmpty else { return }
        let board = NSPasteboard(name: .find)
        board.clearContents()
        board.setString(query, forType: .string)
    }

    /// The file in pieces that draw one at a time.
    static func sections(of text: String) -> [String] { MarkdownFile.sections(of: text) }

    /// Links to other files open in Workbench; web pages open where you
    /// chose in Settings, and anything else goes to the app that handles it.
    private func open(_ url: URL) -> OpenURLAction.Result {
        if url.scheme == nil || url.isFileURL {
            // A link to a heading in this file has nowhere to go yet.
            let path = url.isFileURL ? url.path : url.path(percentEncoded: false)
            guard !path.isEmpty else { return .discarded }
            let target = path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appending(path: path)
            guard FileManager.default.fileExists(atPath: target.path) else { return .discarded }
            openFile(target.standardizedFileURL)
            return .handled
        }
        ArtifactLinks.open(url)
        return .handled
    }
}

/// Which way a Markdown file shows: rendered, or as its text.
struct MarkdownModeSwitch: View {
    @Binding var showsSource: Bool
    /// What the source is written in.
    var format = "Markdown"

    var body: some View {
        UnderlineTabs(label: format, selection: $showsSource,
                      options: [("Preview", false), ("Source", true)], size: Theme.TypeScale.bodySmall)
        .help("Show the file rendered, or as \(format) you can edit")
    }
}
