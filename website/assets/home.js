// The landing page: the live app window and what's new.
(function () {
  "use strict";
  const WB = window.WB;
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const $ = (sel, root = document) => root.querySelector(sel);
  const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

  // ---------- Timers ----------

  function format(seconds) {
    const m = Math.floor(seconds / 60), s = seconds % 60;
    return m ? `${m}m ${String(s).padStart(2, "0")}s` : `${s}s`;
  }
  const timers = () => $$("[data-timer]");
  timers().forEach((el) => { el.textContent = format(+el.dataset.timer); });
  if (!reduceMotion) {
    setInterval(() => {
      if (document.hidden) return;
      timers().forEach((el) => {
        el.dataset.timer = +el.dataset.timer + 1;
        el.textContent = format(+el.dataset.timer);
      });
    }, 1000);
  }

  // The demo uses local examples only. No requests or commands leave the page.
  const sessions = {
    claude: {
      name: "Claude", branch: "shopping-list", status: "Working",
      prompt: "Add a recipe’s ingredients to my shopping list in one tap.",
      reply: "I’ll link each item to its recipe so removing one recipe keeps the rest of your list intact.",
      steps: ["Create the shopping list", "Save items with their recipes", "Add the button to each recipe", "Build the list screen", "Test removing a recipe"],
      files: {
        "ShoppingList.swift": [
          "import Foundation", "import Observation", "", "@Observable", "final class ShoppingList {",
          "    struct Item: Identifiable {", "        let id = UUID()", "        let name: String",
          "        let recipeID: Recipe.ID", "        var isChecked = false", "    }", "",
          "    private(set) var items: [Item] = []", "",
          "    func add(_ recipe: Recipe) {", "        for name in recipe.ingredients {",
          "            items.append(Item(name: name, recipeID: recipe.id))", "        }", "    }", "}",
        ],
        "RecipeDetailView.swift": [
          ".toolbar {", "    Button {", "        store.shoppingList.add(recipe)", "    } label: {",
          '        Label("Add to List", systemImage: "cart.badge.plus")', "    }", "}",
        ],
        "RecipeStore.swift": ["let shoppingList = ShoppingList()"],
      },
      followUp: "The button is in the toolbar. I’ll build the app before moving on to the list screen.",
      command: "xcodebuild -scheme Recipes build",
    },
    codex: {
      name: "Codex", branch: "notebook-export", status: "Needs you",
      prompt: "When I export a walk, keep its date, location and photos with the notes.",
      reply: "The exporter was only saving the text. I added a heading for each walk and a relative link for each photo.",
      steps: ["Keep dates and place names", "Link photos in Markdown", "Run the export tests"],
      files: {
        "NotebookExporter.swift": [
          "func markdown(for entry: Entry) -> String {", "    let date = entry.date.formatted()",
          '    let heading = "## \\(date) · \\(entry.place)"', "    let links = entry.photos.map { photo in",
          '        "![Walk](photos/\\(photo.lastPathComponent))"', "    }",
          '    return ([heading, entry.text] + links)', '        .joined(separator: "\\n\\n")', "}",
        ],
        "ExportTests.swift": ["@Test func keepsPlaceName() {", "    let entry = Entry.sample", "    let text = exporter.markdown(for: entry)", "    #expect(text.contains(entry.place))", "}"],
      },
      followUp: "Can I run the export tests, including the case where a walk has no photos?",
      command: "swift test --filter ExportTests",
    },
    antigravity: {
      name: "Antigravity", branch: "pricing-page", status: "Done",
      prompt: "Give the website a pricing page. Include Free, Pro and Team, and add it to the main navigation.",
      reply: "I used the existing page layout so the navigation and typography stay consistent.",
      steps: ["Check the site layout", "Build three pricing options", "Update navigation", "Verify the production build"],
      files: {
        "pricing.astro": [
          "---", 'import Layout from "../layouts/Layout.astro"', "---", '<Layout title="Pricing">',
          "  <h1>Choose your plan</h1>", '  <section class="plans">', "    <article>Free · $0</article>",
          "    <article>Pro · $8 a month</article>", "    <article>Team · $20 a seat</article>", "  </section>", "</Layout>",
        ],
        "Header.astro": ['<a href="/pricing">Pricing</a>'],
      },
      followUp: "The build passed. All three plans are on /pricing, and the new header link works on desktop and mobile.",
      command: "npm run build",
    },
  };

  const stage = $(".stage");
  const chat = $(".conversation");
  const diff = $(".diff");
  const chatTab = $('[data-view="chat"]');
  const diffTab = $('[data-view="diff"]');
  const spark = '<svg class="spark" aria-hidden="true"><use href="#spark"/></svg>';
  const svg = (d, box = 16) => `<svg viewBox="0 0 ${box} ${box}" aria-hidden="true">${d}</svg>`;
  const icon = {
    commit: svg('<circle cx="8" cy="8" r="6.2"/><path d="m5.4 8.2 1.8 1.8 3.4-3.6"/>'),
    push: svg('<circle cx="8" cy="8" r="6.2"/><path d="M8 11V5.2M5.6 7.4 8 5l2.4 2.4"/>'),
    attach: svg('<path d="m10.5 5-4.6 4.7a1.3 1.3 0 0 0 1.9 1.8l5-5.1a2.6 2.6 0 0 0-3.7-3.7L4 7.9a3.9 3.9 0 0 0 5.5 5.5l3.9-3.9"/>'),
    slash: svg('<circle cx="8" cy="8" r="6.2"/><path d="m5.5 10.5 5-5"/>'),
    updown: svg('<path d="m5 6 3-3 3 3M5 10l3 3 3-3"/>'),
    up: svg('<path d="M8 13V3.5M4 7.5l4-4 4 4"/>'),
  };
  let answer = null;
  let active = "claude";
  let built = false;

  // Escape the sample code before adding the syntax colors.
  function code(lines) {
    return lines.map((line, index) => {
      const html = line.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;")
        .replace(/"[^"]*"|\b(import|let|var|struct|class|final|func|private|return|for|in|false)\b|\b[A-Z]\w*/g,
          (word, keyword) => `<span class="${keyword ? "kw" : word.startsWith('"') ? "str" : "type"}">${word}</span>`);
      return `<span style="--line-index:${index}">${html}</span>`;
    }).join("");
  }

  function view(file) {
    if (file) {
      const lines = sessions[active].files[file];
      diffTab.textContent = file;
      diff.innerHTML = `<strong>${file}</strong> · Changes <em>+${lines.length}</em><pre>${code(lines)}</pre>`;
      diff.scrollTop = 0;
    }
    chat.hidden = !!file;
    diff.hidden = !file;
    chatTab.setAttribute("aria-pressed", !file);
    diffTab.setAttribute("aria-pressed", !!file);
  }

  function renderSession(id) {
    active = id;
    $(".aw").dataset.agent = id;
    const s = sessions[id];
    const model = $(`.models [data-session="${id}"]`);
    const files = Object.entries(s.files);
    const answered = id === "codex" && answer;
    const status = answered ? "Done" : s.status;
    const waiting = status === "Needs you";
    const done = status === "Done";
    const skipped = answered && answer === "deny";
    const buildPassed = id === "claude" && built;
    const count = done && !skipped ? s.steps.length : buildPassed ? 3 : 2;
    const total = files.reduce((sum, [, lines]) => sum + lines.length, 0);
    const result = answer === "deny" ? "Skipped the tests. The changes are ready for your review." : "All 8 export tests passed, including walks with no photos.";
    $$("[data-session]").forEach((b) => b.setAttribute("aria-pressed", b.dataset.session === id));
    $("[data-waiting]").hidden = !!answer;
    $('.projects [data-session="codex"]').classList.toggle("waiting", !answer);
    $("[data-request]").textContent = answer ? result : "Codex wants to run the export tests.";
    chatTab.innerHTML = `${$("svg", model).outerHTML} ${s.name} <b class="${waiting ? "ask" : done ? "ok" : "busy"}">${status}</b>`;
    diffTab.textContent = files[0][0];

    const changes = files.map(([file, lines]) => `<button data-file="${file}">${file}<em>+${lines.length}</em></button>`).join("");
    $(".inspector").innerHTML = `
      <div class="panel-tabs"><strong>Changes ${files.length}</strong> Files　 Artifacts</div>
      <section><strong>⌄ Checklist</strong><span>${count} of ${s.steps.length}</span>
        <div class="meter"><i style="width:${100 * count / s.steps.length}%"></i></div>
        ${s.steps.map((step, i) => `<div class="step ${i < count ? "checked" : i === count && !skipped ? "current" : ""}">${step}</div>`).join("")}
      </section>
      <section><strong><svg aria-hidden="true"><use href="#branch"/></svg> ${s.branch}</strong> → main
        <div class="branch-status">Not pushed yet</div>
        <div class="actions"><b class="sb sb-primary">${icon.commit}Commit</b><b class="sb">${icon.push}Push</b></div>
      </section>
      <section><div class="scope"><strong>All changes ${files.length}</strong> Last turn ${files.length}<span class="review">Review</span></div>
        <strong>⌄ Unstaged</strong> ${files.length}<em>+${total}</em>${changes}
      </section>`;

    const [file, lines] = files[0];
    chat.innerHTML = `
      <div class="messages">
        <div class="prompt">${s.prompt}</div>
        <p>${spark}${s.reply}</p>
        <div class="edit">
          <button data-file="${file}">Edited <code>${file}</code> <em>+${lines.length}</em> ›</button>
          <pre>${code(lines.slice(0, 9))}</pre>
        </div>
        ${files.slice(1).map(([name, content]) => `<button data-file="${name}">Edited <code>${name}</code> <em>+${content.length}</em> ›</button>`).join("")}
        <p>${spark}${answered ? result : s.followUp}</p>
        ${waiting ? "" : `<div class="command"><code>${s.command}</code> ${done || buildPassed ? `<em>${skipped ? "Skipped" : "✓ Passed"}</em>` : spark}</div>`}
      </div>
      ${waiting ? `<div class="permission plate"><strong>Codex wants to run</strong><code>${s.command}</code>
        <div class="answers"><button class="sb" data-answer="deny">Deny</button><button class="sb sb-answer" data-answer="allow">Allow</button></div></div>` :
        `<div class="composer plate">
          ${done ? "" : `<div class="composer-status"><i></i><strong>${$("[data-action]").textContent}</strong><kbd>esc</kbd></div>`}
          <div class="composer-field">${done ? "Message " + s.name : `Queue a message for when ${s.name} finishes this step`}</div>
          <div class="composer-bar">${icon.attach}${icon.slash}<span class="model-pick">${$("small", model).textContent} ${icon.updown}</span>
            ${done ? `<b class="send">${icon.up}</b>` : `<i class="ring"></i><b class="send stop"></b>`}</div>
        </div>`}
      ${answered ? '<button class="replay" data-answer="reset">Replay permission request</button>' : ""}`;
    view(null);
    if (answered) $(".messages").scrollTop = $(".messages").scrollHeight;
  }

  $(".aw").hidden = false;
  renderSession(active);
  // Play the build once as the demo comes into view. Update in place so a
  // visitor reading a diff doesn't lose their scroll position or focus.
  function finishBuild() {
    built = true;
    $(".projects").classList.add("advanced");
    $("[data-action]").textContent = "Editing ShoppingListView.swift";
    $("[data-task]").textContent = "Building the list screen";
    $(".progress span").textContent = "3/5";
    if (active !== "claude") return;
    $(".command .spark").outerHTML = "<em>✓ Passed</em>";
    $(".composer strong").textContent = "Editing ShoppingListView.swift";
    $(".meter i").style.width = "60%";
    $(".inspector section > span").textContent = "3 of 5";
    const current = $(".step.current");
    current.className = "step checked";
    current.nextElementSibling.classList.add("current");
  }
  if (!reduceMotion) {
    const playback = new IntersectionObserver(([entry]) => {
      if (entry.intersectionRatio < 0.4) return;
      playback.disconnect();
      entry.target.classList.add("in-view");
      setTimeout(finishBuild, 5200);
    }, { threshold: 0.4 });
    playback.observe($(".aw"));
  }
  stage.addEventListener("click", (e) => {
    const button = e.target.closest("button");
    if (!button) return;
    const { session, file, answer: choice, view: tab } = button.dataset;
    if (session) {
      renderSession(session);
      if (button.closest(".models") && $(".aw").getBoundingClientRect().top < 0) {
        stage.scrollIntoView();
      }
    }
    if (tab) view(tab === "diff" ? diffTab.textContent : null);
    if (file) {
      view(file);
      diffTab.focus({ preventScroll: true });
    }
    if (choice) {
      answer = choice === "reset" ? null : choice;
      renderSession("codex");
      $(".replay, [data-answer]", chat).focus({ preventScroll: true });
    }
  });

  // Change the scene when each stretch of the page comes into view.
  const scenery = $(".scenery");
  new IntersectionObserver(([entry]) => {
    scenery.classList.toggle("by-lake", entry.isIntersecting);
  }).observe($(".lakeside"));
  new IntersectionObserver(([entry]) => {
    scenery.classList.toggle("at-shore", entry.intersectionRatio >= 0.7);
  }, { threshold: 0.7 }).observe($(".shore"));

  // Play each illustration once, leaving the text still as it scrolls.
  if (!reduceMotion) {
    const illustrations = new IntersectionObserver((entries) => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        illustrations.unobserve(entry.target);
        entry.target.classList.add("in-view");
      }
    });
    $$(".shot, .agents, .phone-media, .term").forEach((el) => illustrations.observe(el));
  }

  // Screenshot galleries and full-size view.
  $$("[data-gallery]").forEach((gallery) => {
    const image = $("img", gallery);
    const caption = $("figcaption", gallery);
    if (caption) caption.textContent = $("button span", gallery).textContent;
    $$("[data-image]", gallery).forEach((button) => {
      button.addEventListener("click", () => {
        $$("[data-image]", gallery).forEach((b) => b.setAttribute("aria-pressed", b === button));
        image.src = `assets/img/${button.dataset.image}.webp`;
        image.alt = button.dataset.alt || `Recipes in the ${button.textContent} theme`;
        if (caption) caption.textContent = $("span", button).textContent;
      });
    });
  });

  const viewer = $(".viewer");
  $$(".shot").forEach((image) => {
    const button = document.createElement("button");
    button.className = "zoom";
    button.setAttribute("aria-haspopup", "dialog");
    image.replaceWith(button);
    button.append(image);
    button.addEventListener("click", () => {
      $("img", viewer).src = image.src;
      $("img", viewer).alt = image.alt;
      viewer.showModal();
      viewer.scrollLeft = (viewer.scrollWidth - viewer.clientWidth) / 2;
    });
  });
  viewer.addEventListener("click", () => viewer.close());

  // ---------- What's new ----------

  const whatsNew = $("[data-whats-new]");
  if (whatsNew) {
    WB.fetchReleases().then((releases) => {
      const latest = releases[0];
      if (!latest) return;
      const heads = latest.body.split("\n")
        .filter((line) => /^##\s+/.test(line))
        .map((line) => line.replace(/^##\s+/, "").trim())
        .slice(0, 5);
      if (!heads.length) return;
      const list = $("[data-latest-heads]", whatsNew);
      heads.forEach((text) => {
        const li = document.createElement("li");
        li.textContent = text;
        list.append(li);
      });
      $("[data-latest-date]", whatsNew).textContent = `Released ${new Date(latest.date).toLocaleDateString(undefined, { month: "long", day: "numeric", year: "numeric" })}`;
      whatsNew.hidden = false;
    }).catch(() => { /* the section stays hidden */ });
  }
})();
