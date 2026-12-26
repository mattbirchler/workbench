import Foundation

/// A web page as text an agent can act on: its headings and words, with a
/// number on everything that can be clicked or typed in.
enum PageOutline {
    /// The longest outline handed back unless all of it is asked for. A
    /// big page would otherwise fill the agent's context.
    static let limit = 8000

    /// What both the outline and the actions use: what counts as something
    /// you can click or type in, and what it's called.
    static let library = #"""
    const SKIP = new Set(["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "SVG", "HEAD", "META", "LINK", "IFRAME", "CANVAS", "VIDEO", "AUDIO", "OBJECT"]);
    const BLOCK = new Set(["P", "DIV", "SECTION", "ARTICLE", "MAIN", "HEADER", "FOOTER", "NAV", "ASIDE", "UL", "OL", "LI", "TABLE", "TR", "FORM",
      "FIELDSET", "H1", "H2", "H3", "H4", "H5", "H6", "BLOCKQUOTE", "PRE", "DL", "DT", "DD", "FIGURE", "FIGCAPTION", "DETAILS", "SUMMARY", "DIALOG", "LABEL", "BR", "HR"]);
    const ROLES = new Set(["button", "link", "checkbox", "radio", "tab", "menuitem", "switch", "option", "combobox", "textbox", "searchbox"]);
    const clean = text => (text || "").replace(/\s+/g, " ").trim();
    const short = (text, max) => { text = clean(text); return text.length > max ? text.slice(0, max - 1) + "…" : text; };

    function hidden(el) {
      if (el.hidden || el.getAttribute("aria-hidden") === "true") return true;
      const style = getComputedStyle(el);
      return style.display === "none" || style.visibility === "hidden";
    }

    function kind(el) {
      const tag = el.tagName, role = el.getAttribute("role");
      if (tag === "A" && el.hasAttribute("href")) return "link";
      if (tag === "BUTTON" || (tag === "INPUT" && ["button", "submit", "reset", "image"].includes(el.type))) return "button";
      if (tag === "INPUT") return el.type === "hidden" ? null : (["checkbox", "radio"].includes(el.type) ? el.type : "field");
      if (tag === "TEXTAREA" || el.isContentEditable && !el.parentElement.isContentEditable) return "field";
      if (tag === "SELECT") return "menu";
      if (tag === "SUMMARY") return "button";
      if (role && ROLES.has(role)) return ["textbox", "searchbox", "combobox"].includes(role) ? "field" : role;
      if (el.hasAttribute("onclick") || el.tabIndex >= 0 && tag !== "BODY" && getComputedStyle(el).cursor === "pointer") return "button";
      return null;
    }

    function name(el) {
      const labelled = el.getAttribute("aria-labelledby");
      const byLabel = labelled && labelled.split(/\s+/).map(id => document.getElementById(id)?.textContent || "").join(" ");
      const label = el.labels && el.labels.length ? el.labels[0].textContent : "";
      const image = el.querySelector && el.querySelector("img[alt]");
      return short(el.getAttribute("aria-label") || byLabel || label || (el.tagName === "INPUT" || el.tagName === "TEXTAREA" || el.tagName === "SELECT" ? "" : el.innerText)
        || el.getAttribute("placeholder") || el.getAttribute("title") || el.value && el.type !== "password" && ["button", "submit", "reset"].includes(el.type) && el.value
        || (image && image.alt) || el.getAttribute("name") || "", 80);
    }

    """#

    /// Run in the page. It returns the outline as lines, and leaves each
    /// numbered thing marked with `data-bench-ref` so a later click or
    /// keystroke can find it again.
    static let script = library + #"""
    const lines = [];
    let buffer = "";
    let count = 0;
    document.querySelectorAll("[data-bench-ref]").forEach(e => e.removeAttribute("data-bench-ref"));
    const flush = () => { const text = clean(buffer); if (text) lines.push(text); buffer = ""; };

    function describe(el, what) {
      count += 1;
      el.setAttribute("data-bench-ref", String(count));
      let line = "[" + count + "] " + what;
      const label = name(el);
      if (label) line += " " + JSON.stringify(label);
      if (what === "field") {
        const type = el.tagName === "INPUT" ? el.type : "text";
        if (type === "password") line += " (password)";
        else {
          if (type !== "text") line += " (" + type + ")";
          const value = el.isContentEditable ? el.innerText : el.value;
          if (clean(value)) line += " = " + JSON.stringify(short(value, 80));
        }
      }
      if (what === "menu") {
        const picked = el.selectedOptions && el.selectedOptions[0];
        if (picked) line += " = " + JSON.stringify(short(picked.textContent, 60));
        const others = Array.from(el.options || []).filter(o => o !== picked).slice(0, 12).map(o => short(o.textContent, 40));
        if (others.length) line += " (also: " + others.join(", ") + ")";
      }
      if (what === "checkbox" || what === "radio" || what === "switch") line += (el.checked || el.getAttribute("aria-checked") === "true") ? " (on)" : " (off)";
      if (what === "link") {
        const href = el.getAttribute("href") || "";
        if (href && !href.startsWith("javascript:") && href !== "#") line += " -> " + short(href, 100);
      }
      if (el.disabled || el.getAttribute("aria-disabled") === "true") line += " (disabled)";
      return line;
    }

    function walk(node) {
      if (node.nodeType === Node.TEXT_NODE) { buffer += node.textContent; return; }
      if (node.nodeType !== Node.ELEMENT_NODE) return;
      const el = node, tag = el.tagName.toUpperCase();
      if (SKIP.has(tag) || hidden(el)) return;
      const what = kind(el);
      if (what) {
        flush();
        lines.push(describe(el, what));
        return;
      }
      if (tag === "IMG") { const alt = clean(el.alt); if (alt) buffer += " [image: " + alt + "] "; return; }
      const heading = /^H[1-6]$/.test(tag);
      const block = BLOCK.has(tag) || ["block", "flex", "grid", "list-item", "table", "table-row"].includes(getComputedStyle(el).display);
      if (block) flush();
      if (heading) {
        const text = clean(el.innerText);
        if (text) lines.push("#".repeat(Number(tag[1])) + " " + text);
        // Links and buttons inside a heading still get their numbers.
        el.querySelectorAll("a[href], button").forEach(inner => { if (!hidden(inner)) lines.push(describe(inner, kind(inner) || "button")); });
        return;
      }
      if (tag === "LI") buffer += "- ";
      if (tag === "TD" || tag === "TH") buffer += " | ";
      for (const child of el.childNodes) walk(child);
      if (el.shadowRoot) for (const child of el.shadowRoot.childNodes) walk(child);
      if (block) flush();
    }

    walk(document.body);
    flush();
    return { title: document.title, lines: lines, count: count,
             width: window.innerWidth, height: window.innerHeight,
             fullHeight: Math.max(document.documentElement.scrollHeight, document.body.scrollHeight), scrollY: Math.round(window.scrollY) };
    """#

    /// What the script hands back.
    struct Result: Equatable {
        var title = ""
        var lines: [String] = []
        var count = 0
        var width = 0
        var height = 0
        var fullHeight = 0
        var scrollY = 0

        init(_ value: Any?) {
            guard let value = value as? [String: Any] else { return }
            title = value["title"] as? String ?? ""
            lines = value["lines"] as? [String] ?? []
            count = (value["count"] as? NSNumber)?.intValue ?? 0
            width = (value["width"] as? NSNumber)?.intValue ?? 0
            height = (value["height"] as? NSNumber)?.intValue ?? 0
            fullHeight = (value["fullHeight"] as? NSNumber)?.intValue ?? 0
            scrollY = (value["scrollY"] as? NSNumber)?.intValue ?? 0
        }
    }

    /// The outline as the command prints it: where the page is, then its
    /// lines, cut at `limit` unless all of it was asked for.
    static func text(_ result: Result, address: String, all: Bool) -> String {
        var head = result.title.isEmpty ? address : "\(result.title) (\(address))"
        if result.fullHeight > result.height, result.height > 0 {
            let screens = (Double(result.fullHeight) / Double(result.height) * 10).rounded() / 10
            head += "\nThe page is \(screens.formatted()) screens tall" + (result.scrollY > 0 ? ", scrolled down \(result.scrollY) points." : ".")
        }
        guard !result.lines.isEmpty else { return head + "\n\nThe page has nothing on it to read." }
        var body = ""
        var cut = false
        for line in result.lines {
            if !all, body.count + line.count > limit {
                cut = true
                break
            }
            body += line + "\n"
        }
        var text = head + "\n\n" + body
        if cut { text += "\nThat's the first part of a long page. `bench page read --all` prints all of it." }
        if result.count > 0 {
            text += "\nNumbers in [brackets] name what can be clicked or typed in."
        }
        return text.trimmingCharacters(in: .newlines)
    }
}
