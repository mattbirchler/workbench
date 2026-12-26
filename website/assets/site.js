// Shared by every page: the header, the latest release behind each
// download button, and anonymous counts of page views and download clicks.
(function () {
  "use strict";

  // Releases are made in the source repo. Those from before it went public
  // stay in bench-releases, and both are listed.
  const RELEASES_REPOS = ["mattbirchler/workbench", "mattbirchler/bench-releases"];
  const releasesAPI = (repo) => `https://api.github.com/repos/${repo}/releases?per_page=100`;
  const CACHE_KEY = "wb-releases-v4";
  const CACHE_MINUTES = 5;

  // A reload means "show me what's new", so it skips the saved copy.
  function isReload() {
    try {
      const nav = performance.getEntriesByType("navigation")[0];
      return nav ? nav.type === "reload" : performance.navigation.type === 1;
    } catch (e) { return false; }
  }

  // ---------- Releases ----------

  let releasesPromise = null;

  function fetchReleases() {
    if (releasesPromise) return releasesPromise;
    releasesPromise = (async () => {
      try {
        const cached = JSON.parse(sessionStorage.getItem(CACHE_KEY) || "null");
        if (!isReload() && cached && Date.now() - cached.at < CACHE_MINUTES * 60e3) return cached.releases;
      } catch (e) { /* no storage */ }
      // One repo failing to answer still lists the other's releases.
      const answers = await Promise.allSettled(RELEASES_REPOS.map(async (repo) => {
        const response = await fetch(releasesAPI(repo), {
          headers: { Accept: "application/vnd.github+json" },
          cache: "no-cache",
        });
        if (!response.ok) throw new Error(`GitHub answered ${response.status}`);
        return response.json();
      }));
      const found = answers.filter((a) => a.status === "fulfilled").flatMap((a) => a.value);
      if (!answers.some((a) => a.status === "fulfilled")) throw answers[0].reason;
      const seen = new Set();
      const releases = found
        .filter((r) => !r.draft && !r.prerelease)
        .filter((r) => !seen.has(r.tag_name) && seen.add(r.tag_name))
        .sort((a, b) => new Date(b.published_at) - new Date(a.published_at))
        .map((r) => {
          // The disk image when a release has one, otherwise the zip.
          const assets = r.assets || [];
          const asset = assets.find((a) => /\.dmg$/i.test(a.name)) || assets.find((a) => /\.zip$/i.test(a.name));
          const match = /^v?([\d.]+)-(\d+)$/.exec(r.tag_name) || [];
          return {
            tag: r.tag_name,
            name: r.name || r.tag_name,
            version: match[1] || r.tag_name.replace(/^v/, ""),
            build: match[2] || "",
            date: r.published_at,
            body: r.body || "",
            url: r.html_url,
            download: asset ? asset.browser_download_url : r.html_url,
            size: asset ? asset.size : 0,
            format: asset ? asset.name.split(".").pop().toLowerCase() : "",
          };
        });
      try { sessionStorage.setItem(CACHE_KEY, JSON.stringify({ at: Date.now(), releases })); } catch (e) { /* full */ }
      return releases;
    })();
    releasesPromise.catch(() => { releasesPromise = null; });
    return releasesPromise;
  }

  // Download buttons point at the newest release's disk image, in whichever
  // repo it is. Until GitHub answers (or if it doesn't), they keep the
  // address in the page, which always gives a release that updates itself.
  function wireDownloads() {
    fetchReleases().then((releases) => {
      const latest = releases[0];
      if (!latest) return;
      if (latest.format === "dmg") {
        document.querySelectorAll("[data-download]").forEach((a) => { a.href = latest.download; });
      }
      document.querySelectorAll("[data-latest-version]").forEach((el) => { el.textContent = latest.version; });
    }).catch(() => { /* the version text keeps its default */ });
  }

  // ---------- Header ----------

  function wireHeader() {
    const header = document.querySelector(".site-header");
    if (!header) return;
    const update = () => header.classList.toggle("scrolled", window.scrollY > 8);
    update();
    window.addEventListener("scroll", update, { passive: true });
  }

  // ---------- Page views ----------

  // One anonymous event per page, and one per download click, sent straight to PostHog: no cookies and
  // no script from anyone else. The random ID lasts as long as the tab, so
  // a visit across pages counts once, and nothing ties one visit to the
  // next. PostHog is told not to look up a location, and the project
  // discards IP addresses. privacy.html says all of this; keep them in step.
  const POSTHOG_URL = "https://us.i.posthog.com/i/v0/e/";
  const POSTHOG_TOKEN = "phc_rBkGD8e38uUJjekGXqxFiBGNaJnDQf8A5TADoNRehTAc";
  const VISIT_KEY = "wb-visit";

  // Sends one event, with the page it happened on.
  function track(event, properties) {
    try {
      // Only the live site counts, and never someone who asked not to be tracked.
      if (!/(^|\.)workbenchapp\.dev$/.test(location.hostname)) return;
      if (navigator.doNotTrack === "1" || navigator.globalPrivacyControl) return;
      let visit = sessionStorage.getItem(VISIT_KEY);
      if (!visit) {
        visit = crypto.randomUUID();
        sessionStorage.setItem(VISIT_KEY, visit);
      }
      fetch(POSTHOG_URL, {
        method: "POST",
        // Lets a click's event finish sending as the page leaves for the download.
        keepalive: true,
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          api_key: POSTHOG_TOKEN,
          event,
          distinct_id: visit,
          properties: Object.assign({
            app: "Workbench Website",
            $current_url: location.origin + location.pathname,
            $host: location.hostname,
            $pathname: location.pathname,
            $process_person_profile: false,
            $geoip_disable: true,
          }, properties),
        }),
      }).catch(() => {});
    } catch (e) {}
  }

  function sendPageView() {
    let referrer = "";
    try {
      const from = document.referrer && new URL(document.referrer);
      // Where a visit came from, not which page of the site was before this one.
      if (from && from.hostname !== location.hostname) referrer = from.hostname;
    } catch (e) {}
    track("$pageview", { $referring_domain: referrer || "$direct" });
  }

  // ---------- Download clicks ----------

  // Counts clicks on any link to the Mac app's disk image (the buttons, and
  // older versions on the releases page) or to the iPhone app's App Store
  // page. One listener on the page, so links added later count too.
  function wireDownloadClicks() {
    document.addEventListener("click", (event) => {
      const link = event.target.closest && event.target.closest("a[href]");
      if (!link) return;
      let platform = null;
      if (/\.(dmg|zip)$/i.test(link.pathname)) platform = "mac";
      else if (link.hostname === "apps.apple.com") platform = "iphone";
      if (platform) track("download_clicked", { platform });
    });
  }

  // ---------- Copy buttons ----------

  // Buttons with data-copy put that text on the clipboard and show a check
  // for a moment. Copying the Homebrew command counts as a download.
  function wireCopyButtons() {
    document.querySelectorAll("[data-copy]").forEach((button) => {
      const use = button.querySelector("use");
      const done = button.querySelector(".brew-done");
      let timer = null;
      button.addEventListener("click", async () => {
        try { await navigator.clipboard.writeText(button.dataset.copy); } catch (e) { return; }
        button.classList.add("copied");
        if (use) use.setAttribute("href", "#check");
        if (done) done.textContent = "Copied";
        clearTimeout(timer);
        timer = setTimeout(() => {
          button.classList.remove("copied");
          if (use) use.setAttribute("href", "#copy");
          if (done) done.textContent = "";
        }, 1800);
        if (button.dataset.copy.startsWith("brew ")) track("download_clicked", { platform: "homebrew" });
      });
    });
  }

  document.addEventListener("DOMContentLoaded", () => {
    wireHeader();
    wireCopyButtons();
    wireDownloads();
    wireDownloadClicks();
    sendPageView();
  });

  // Chrome and Safari can restore a page from memory when you come back to
  // it. If that copy is older than the cache, load the page again.
  const loadedAt = Date.now();
  window.addEventListener("pageshow", (event) => {
    if (event.persisted && Date.now() - loadedAt > CACHE_MINUTES * 60e3) location.reload();
  });

  window.WB = { fetchReleases, RELEASES_REPOS };
})();
