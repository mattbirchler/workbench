import Foundation

/// The scripts behind `bench page click`, `type` and `wait`.
enum PageActions {
    /// Finds the thing named by number or by words, shows who's about to
    /// touch it, then clicks it or types in it. Returns `did` (what
    /// happened, in words) or `error`.
    ///
    /// Arguments: `action` ("click" or "type"), `target`, `text`, `enter`
    /// and `agent` (the name on the outline's label).
    static let script = PageOutline.library + #"""
    const candidates = () => Array.from(document.querySelectorAll("*")).filter(el => !SKIP.has(el.tagName.toUpperCase()) && kind(el) && visible(el));
    function visible(el) {
      for (let e = el; e && e.nodeType === 1; e = e.parentElement) if (hidden(e)) return false;
      return true;
    }
    const say = el => kind(el) + (name(el) ? " " + JSON.stringify(name(el)) : "");

    function find(target) {
      if (/^\d+$/.test(target)) {
        const el = document.querySelector('[data-bench-ref="' + target + '"]');
        if (!el) return { error: "There's no [" + target + "] on the page now. Run `bench page read` again: the numbers change when the page does." };
        return { el: el };
      }
      const wanted = clean(target).toLowerCase();
      const all = candidates().map(el => ({ el: el, name: name(el).toLowerCase() })).filter(c => c.name);
      let matches = all.filter(c => c.name === wanted);
      if (!matches.length) matches = all.filter(c => c.name.includes(wanted));
      // A button inside a link, say, is one thing to click, not two.
      matches = matches.filter(c => !matches.some(other => other !== c && c.el.contains(other.el)));
      if (!matches.length) return { error: "Nothing on the page to click or type in is called " + JSON.stringify(target) + ". `bench page read` lists what's there." };
      if (matches.length > 1) {
        return { error: matches.length + " things are called that: " + matches.slice(0, 6).map(c => say(c.el)).join(", ")
          + ". Run `bench page read` and use the number of the one you mean." };
      }
      return { el: matches[0].el };
    }

    async function point(el) {
      el.scrollIntoView({ block: "center", inline: "center" });
      await new Promise(done => setTimeout(done, 120));
      const rect = el.getBoundingClientRect();
      const ring = document.createElement("div");
      ring.style.cssText = "position:fixed;z-index:2147483647;pointer-events:none;box-sizing:border-box;border:2px solid #e8590c;border-radius:7px;"
        + "box-shadow:0 0 0 4px rgba(232,89,12,.22);transition:opacity .25s;"
        + "left:" + (rect.left - 4) + "px;top:" + (rect.top - 4) + "px;width:" + (rect.width + 8) + "px;height:" + (rect.height + 8) + "px";
      const label = document.createElement("div");
      label.textContent = agent;
      label.style.cssText = "position:absolute;left:-2px;" + (rect.top > 30 ? "top:-22px;" : "bottom:-22px;")
        + "background:#e8590c;color:#fff;font:600 11px -apple-system,system-ui,sans-serif;padding:2px 7px;border-radius:5px;white-space:nowrap";
      ring.appendChild(label);
      document.documentElement.appendChild(ring);
      // Long enough to see what's about to be touched.
      await new Promise(done => setTimeout(done, 450));
      setTimeout(() => { ring.style.opacity = "0"; setTimeout(() => ring.remove(), 260); }, 350);
      return rect;
    }

    const found = find(String(target));
    if (found.error) return found;
    const el = found.el;
    if (!visible(el)) return { error: say(el) + " is hidden right now, so there's nothing to " + action + "." };
    if (el.disabled || el.getAttribute("aria-disabled") === "true") return { error: say(el) + " is disabled right now." };

    if (action === "click") {
      const what = say(el);
      const rect = await point(el);
      const at = { bubbles: true, cancelable: true, composed: true, view: window, clientX: rect.left + rect.width / 2, clientY: rect.top + rect.height / 2, button: 0 };
      el.dispatchEvent(new PointerEvent("pointerdown", at));
      el.dispatchEvent(new MouseEvent("mousedown", at));
      if (typeof el.focus === "function") el.focus({ preventScroll: true });
      el.dispatchEvent(new PointerEvent("pointerup", at));
      el.dispatchEvent(new MouseEvent("mouseup", at));
      el.click();
      return { did: "Clicked " + what + "." };
    }

    // Typing.
    const tag = el.tagName;
    const secret = tag === "INPUT" && (el.type === "password" || /password|one-time-code|cc-/i.test(el.getAttribute("autocomplete") || ""));
    if (secret) return { error: "Workbench doesn't type passwords, codes or card numbers. Ask the user to fill that one in." };
    const what = say(el);
    if (tag === "SELECT") {
      const wanted = clean(text).toLowerCase();
      const options = Array.from(el.options);
      const option = options.find(o => clean(o.textContent).toLowerCase() === wanted) || options.find(o => o.value.toLowerCase() === wanted)
        || options.find(o => clean(o.textContent).toLowerCase().includes(wanted));
      if (!option) return { error: what + " has no choice called " + JSON.stringify(text) + ". It has: " + options.slice(0, 20).map(o => clean(o.textContent)).join(", ") + "." };
      await point(el);
      el.value = option.value;
      el.dispatchEvent(new Event("input", { bubbles: true }));
      el.dispatchEvent(new Event("change", { bubbles: true }));
      return { did: "Chose " + JSON.stringify(clean(option.textContent)) + " in " + what + "." };
    }
    const editable = el.isContentEditable;
    const field = tag === "TEXTAREA" || (tag === "INPUT" && !["checkbox", "radio", "button", "submit", "reset", "file", "image", "range", "color"].includes(el.type));
    if (!field && !editable) return { error: what + " isn't something to type in. Use `bench page click` for it." };
    if (el.readOnly) return { error: what + " can't be changed." };
    await point(el);
    el.focus({ preventScroll: true });
    if (editable) {
      const range = document.createRange();
      range.selectNodeContents(el);
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      document.execCommand("insertText", false, text);
    } else {
      const proto = tag === "TEXTAREA" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      Object.getOwnPropertyDescriptor(proto, "value").set.call(el, text);
      el.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertText", data: text }));
      el.dispatchEvent(new Event("change", { bubbles: true }));
    }
    let did = "Typed " + JSON.stringify(short(text, 60)) + " in " + what + ".";
    if (enter) {
      const key = { key: "Enter", code: "Enter", keyCode: 13, which: 13, bubbles: true, cancelable: true };
      const go = el.dispatchEvent(new KeyboardEvent("keydown", key));
      el.dispatchEvent(new KeyboardEvent("keypress", key));
      el.dispatchEvent(new KeyboardEvent("keyup", key));
      if (go && el.form && tag === "INPUT") el.form.requestSubmit();
      did += " Pressed Return.";
    }
    return { did: did };
    """#

    /// Whether some words are on the page, as a person would read them.
    static let hasText = #"""
    const want = String(text).replace(/\s+/g, " ").trim().toLowerCase();
    return (document.body ? document.body.innerText : "").replace(/\s+/g, " ").toLowerCase().includes(want);
    """#

    /// Added to every page: tells Workbench when you click or type in the
    /// page yourself, which takes the tab back from an agent. A script's
    /// clicks aren't trusted events, so an agent's don't count.
    static let inputScript = #"""
    (function () {
      if (window.__workbenchInput) return;
      window.__workbenchInput = true;
      let last = 0;
      const tell = event => {
        if (!event.isTrusted || Date.now() - last < 500) return;
        last = Date.now();
        try { window.webkit.messageHandlers.workbenchInput.postMessage(event.type); } catch (e) {}
      };
      window.addEventListener("mousedown", tell, true);
      window.addEventListener("keydown", tell, true);
    })();
    """#
}
