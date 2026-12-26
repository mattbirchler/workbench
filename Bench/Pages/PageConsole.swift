import Foundation
import WebKit

/// What a browser tab's page has written to its console, and the errors
/// it has thrown, kept so an agent can ask what went wrong.
@MainActor
final class PageConsole: NSObject, WKScriptMessageHandler {
    struct Entry: Equatable {
        enum Level: String {
            case log, info, debug, warn, error
            /// The page went somewhere: the lines after it are that page's.
            case page
        }

        var level: Level
        var text: String
        /// Where it came from, like "ShoppingList.tsx:42", when the page says.
        var source: String?
    }

    /// The name the page's script posts to.
    static let handlerName = "workbenchConsole"
    /// How many lines are kept. Older ones go.
    static let kept = 400
    /// The longest one line is allowed to be.
    static let longestLine = 2000

    private(set) var entries: [Entry] = []
    /// How many of `entries` have been handed out already.
    private var seen = 0

    /// Added to every page as it starts loading. It passes on what the
    /// page logs, errors nothing caught, promises nothing handled, and
    /// files that failed to load.
    static let script = #"""
    (function () {
      if (window.__workbenchConsole) return;
      window.__workbenchConsole = true;
      const post = (level, text, source) => {
        try { window.webkit.messageHandlers.workbenchConsole.postMessage({ level: level, text: String(text).slice(0, 4000), source: source || "" }); } catch (e) {}
      };
      const show = value => {
        if (typeof value === "string") return value;
        if (value instanceof Error) return (value.name || "Error") + ": " + value.message;
        if (value instanceof Element) return "<" + value.tagName.toLowerCase() + (value.id ? "#" + value.id : "") + ">";
        try { const text = JSON.stringify(value); if (text !== undefined) return text; } catch (e) {}
        return String(value);
      };
      const place = (file, line) => file ? String(file).split(/[?#]/)[0].split("/").pop() + (line ? ":" + line : "") : "";
      const fromStack = error => {
        const match = error && error.stack && String(error.stack).split("\n").map(l => l.match(/([^\/@(\s]+\.[a-z]+)(?:\?[^:]*)?:(\d+):\d+\)?$/i)).find(Boolean);
        return match ? match[1] + ":" + match[2] : "";
      };
      post("page", location.href);
      for (const level of ["log", "info", "debug", "warn", "error"]) {
        const original = console[level];
        console[level] = function (...args) {
          const error = args.find(a => a instanceof Error);
          post(level, args.map(show).join(" "), fromStack(error));
          return original.apply(console, args);
        };
      }
      window.addEventListener("error", event => {
        if (event.target && event.target !== window && event.target.tagName) {
          const el = event.target;
          post("error", "Couldn't load " + (el.src || el.href || el.tagName.toLowerCase()));
        } else {
          post("error", event.error ? show(event.error) : event.message, place(event.filename, event.lineno) || fromStack(event.error));
        }
      }, true);
      window.addEventListener("unhandledrejection", event => {
        post("error", "Unhandled promise rejection: " + show(event.reason), fromStack(event.reason));
      });
    })();
    """#

    /// A page set up to report its console here.
    func attach(to configuration: inout WebPage.Configuration) {
        configuration.userContentController.add(self, name: Self.handlerName)
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let body = message.body as? [String: Any], let text = body["text"] as? String,
                  let level = (body["level"] as? String).flatMap(Entry.Level.init(rawValue:)) else { return }
            add(Entry(level: level, text: text, source: (body["source"] as? String).flatMap { $0.isEmpty ? nil : $0 }))
        }
    }

    func add(_ entry: Entry) {
        var entry = entry
        if entry.text.count > Self.longestLine { entry.text = String(entry.text.prefix(Self.longestLine)) + "…" }
        entries.append(entry)
        if entries.count > Self.kept {
            let extra = entries.count - Self.kept
            entries.removeFirst(extra)
            seen = max(0, seen - extra)
        }
    }

    /// Errors nobody has been shown yet.
    var unseenErrors: Int { entries[seen...].filter { $0.level == .error }.count }

    /// The lines since the last time this was asked, or all that are kept.
    func take(all: Bool) -> [Entry] {
        let lines = all ? entries : Array(entries[seen...])
        seen = entries.count
        return lines
    }

    /// The lines as `bench page console` prints them.
    static func text(_ lines: [Entry], all: Bool) -> String {
        // A page that only loaded has said nothing.
        guard lines.contains(where: { $0.level != .page }) else {
            return all ? "The page's console is empty." : "Nothing new in the page's console since the last look."
        }
        let errors = lines.filter { $0.level == .error }.count
        let warnings = lines.filter { $0.level == .warn }.count
        var counts: [String] = []
        if errors > 0 { counts.append("\(errors) error\(errors == 1 ? "" : "s")") }
        if warnings > 0 { counts.append("\(warnings) warning\(warnings == 1 ? "" : "s")") }
        let head = (all ? "The page's console" : "New in the page's console") + (counts.isEmpty ? ", no errors:" : ", with \(counts.joined(separator: " and ")):")
        let body = lines.map { line -> String in
            switch line.level {
            case .page: return "Loaded \(line.text)"
            default:
                let label = line.level.rawValue.padding(toLength: 5, withPad: " ", startingAt: 0)
                return "\(label)  \(line.text)" + (line.source.map { " (\($0))" } ?? "")
            }
        }
        return head + "\n" + body.joined(separator: "\n")
    }
}
