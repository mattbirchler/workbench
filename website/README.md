# Workbench website

A static site with no build step: plain HTML, CSS, and JavaScript. It's live
at https://workbenchapp.dev/, served by GitHub Pages from this repo's
`gh-pages` branch, along with the update feed (`appcast.xml`) and the images
in release notes. Every copy of Workbench reads the feed at that address.
Releases are made in this repo; the ones from before it went public stay in
[bench-releases](https://github.com/mattbirchler/bench-releases/releases),
which is archived.

## Publishing

- `make website` copies this folder onto `gh-pages` and pushes it. Run it
  from main after merging website changes.
- `make publish` does the same copy with every app release.

Only the pages and `assets/` are copied (`scripts/sync-website.sh`), so the
update feed (`appcast.xml`) and the release-note images on `gh-pages` are
never touched. `privacy.html` and `support.html` replace the old ones at the
same URLs, which the App Store listing and the iPhone app link to.

```sh
cd website && python3 -m http.server 8787   # then open http://localhost:8787
```

## Pages

- `index.html` is the landing page. The Sunset hero has landscape and portrait
  artwork, followed by the forest and lake as you scroll. The interactive Mac
  preview uses local sample sessions in `assets/home.js`. All its commands,
  test results and permission prompts are simulated.
- Every other page opens with the top of the same Sunset behind its title
  (`.page-head` in `assets/site.css`). The header, type, buttons and footer
  are in `site.css` too, so all the pages share them. `home.css` is only the
  landing page's own sections.
- `releases.html`: the version history, loaded in the browser from both
  repos' releases on GitHub and merged, newest first. New releases show up on their own, with the same notes that
  `make publish` posts.
- `privacy.html` and `support.html`: the same text as `privacy.md` and
  `support.md` on `gh-pages`. If one changes, change the other.

## How it stays current

- **Download buttons** are pointed at the newest release's disk image, in
  whichever repo it is, once GitHub's list arrives. Until then, or if it
  doesn't, they use the address in the page, this repo's
  `releases/latest/download/Workbench.dmg`, which GitHub points at the newest
  release's disk image.
- **Version history** loads from GitHub's API. Moving between pages reuses
  that list for up to 5 minutes, but a reload always asks GitHub again, and a
  tab Chrome or Safari restores from memory reloads if it's older than that.
- **Colors** are Workbench's Northern Lights theme, always dark. They're at
  the top of `assets/site.css`, taken from `BuiltInThemes.swift`.
- **Screenshots** in `assets/img/` are WebP. Show the app in Northern Lights,
  except where a shot is about the themes themselves.
- **Demo models** are in the session buttons in `index.html`. The preview
  reuses those names in its composer. Check Claude Code's model picker,
  `codex debug models` and `agy models` before updating the examples.

GitHub allows 60 API requests an hour per visitor's IP address. The site makes
two per visit (one per repo) and keeps the result for 5 minutes, so ordinary visitors
never come near that limit.
