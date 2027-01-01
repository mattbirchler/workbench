<img src=".bench/icon.png" alt="Workbench icon" width="128" height="128">

# Workbench

Workbench is a lean Mac terminal I made for working across a bunch of projects
with Claude Code at once. Pick a project in the sidebar and you get terminals
that open in its folder, plus a panel on the right that shows what's changing
in git. OpenAI's Codex and Google's Antigravity work in Workbench too (both
are in beta).

The terminals are [libghostty](https://github.com/ghostty-org/ghostty), so
Workbench picks up your existing Ghostty config: font, theme, keybindings, all
of it.

If you just want to use the app, grab it from
[workbenchapp.dev](https://workbenchapp.dev), or install it with Homebrew:

```sh
brew install mattbirchler/tap/workbench
```

Either way, it keeps itself up to date. The rest of this README covers
building it yourself and a few features that are easier to explain in text.

## Building

```sh
make ghostty   # once: downloads Zig, builds libghostty into vendor/
make build     # builds Workbench.app into build/
make run       # builds and launches
```

Requires Xcode 27 and xcodegen (`brew install xcodegen`).

To sign with your own Apple developer team, copy
`Config/Local.xcconfig.example` to `Config/Local.xcconfig` and fill it in.
That file is gitignored. With no team, the Mac app is signed to run on your
Mac only. The iPhone app needs a team and a bundle id prefix of your own.

A copy you build yourself never checks for updates and sends no analytics.
Only builds I sign do that (see `Analytics/OfficialBuild.swift`).

## Codex (beta)

Workbench is built for Claude Code first, but it can also run Codex in the same
kind of tab. You get the same chat, permission cards, past sessions, recaps and iPhone app,
with Codex's own models and effort levels in the message box. It's offered on
any Mac with `codex` installed. Pick which agent new tabs run in Settings >
Agents, or open one of each from the ＋ menu. Settings > Accounts lists your
Codex sign-ins beside your Claude ones, and each project can use its own.

A few things are still Claude-only for now: Codex's multiple-choice questions and plans
are answered in its terminal, and attaching pictures and switching permission
modes from the chat don't work with Codex yet. See
[docs/codex.md](docs/codex.md) for how it works and what's missing.

## Antigravity (beta)

Workbench can also run Google's Antigravity CLI (`agy`), which means Gemini 4
Neon in a Workbench tab. It's offered on any Mac with `agy` installed, and you
get the same chat, approval cards, past sessions and recaps as with Claude.
Models and effort levels are in the message box, and the sidebar's rings show
your Antigravity plan limits while one of its tabs is in front.

Workbench follows `agy` through a small plugin it installs only when you say
so, from Settings > Agents or from the prompt in an empty Antigravity chat.
The plugin does nothing outside Workbench tabs.

Its multiple-choice questions show up as cards you can answer from the chat.
Some things don't work yet: side questions, attached pictures, and costs (you
get token counts) aren't there yet. See
[docs/antigravity.md](docs/antigravity.md) for the details.

## Project icons

The sidebar shows `.bench/icon.png` from a project's folder (most image
formats work). Right-click a project and pick **Ask Claude to Set Icon** to
have Claude find or make one, or **Choose Icon…** to pick a file yourself.
From a terminal, `bench icon <image file>` does the same, and
`bench icon --reset` goes back to the automatic one.
Without one, Workbench uses an Xcode `AppIcon` image or a web favicon/logo if it
finds one, and falls back to the project's initial.

## Deploys

After a pull request merges, Workbench follows the deploy of its merge commit
and shows "Deploying", "Deployed" or "Deploy failed" beside the project's
branch, with a notification when it finishes. It reads the deployments that
hosts like Railway, Vercel, Netlify and Render post to GitHub, through `gh`, so
there's no account to connect. Repos that never deploy just show nothing.

## Commit, Push, Open PR

Under the branch in the Changes panel are three buttons: **Commit**, **Push**
and **Open PR**. Each sends a message to the project's Claude tab (or opens
one), and Claude does the git work, so the same buttons work whether a repo
lives on GitHub, GitLab or somewhere else. Commit greys out when there's
nothing to commit, Push when everything's pushed, and Open PR turns into a
link once the branch has a pull request. A **Pull** button joins them whenever
the remote has commits you don't. The messages are yours to edit, and
you can add your own, in Settings under Shortcuts. The iPhone app has the same
buttons under its Changes list, with the built-in messages.

## Automations

An automation is a prompt Workbench sends to a new agent on a schedule: every
hour, every day, on weekdays, once a week or once a month. Each run is an
ordinary agent on its own branch, or a new tab in the project's folder for
jobs that only read and report, so you can open it, reply to it and review
what it changed like any other.

```sh
bench schedule --every monday --at 3:00 "Update the dependencies, run the tests, and open a pull request if they pass."
```

They live on the Automations page, under the Overview in the sidebar: make
one with **New Automation**, pause it with its switch, and click it to see how
each run went. Or just ask Claude to "do this every Monday morning".

Each automation can have its own model and effort level, so a quick daily
summary can run on something light while a weekly refactor gets the strongest
model at high effort. Pick them under **Model** when you make or edit one, or
pass `--model` and `--effort` to `bench schedule`. Left alone, a run uses
whatever its agent starts new tabs on.

If you only need one for a while, give it an end date. It runs through that
day, then turns itself off and stays in the list, so you can turn it back on
later with a new date.

Automations belong to the Mac they were made on. With another Mac in the
sidebar, the Automations page shows that Mac's, and you can make, edit, pause
and run them from here. The iPhone app lists them under Automations in its
menu, with a switch to pause each one (or turn an ended one back on) and a
Run Now button.

A few rules keep them from surprising you:

- Workbench doesn't wake a sleeping Mac. A time missed while it slept runs
  once when it wakes, unless that's more than 6 hours late, and you can have
  an automation skip missed times altogether.
- A run is skipped while the one before it is still going.
- A run is skipped while 80% of your Claude plan's 5-hour or weekly limit is
  used, so an automation never spends the last of it. You can change the
  percentage, or turn this off, for each one.
- An automation that can't start 3 times in a row pauses itself and tells you.
- A run that changed nothing doesn't pile up: its branch and worktree are
  removed when the next run starts.

## Agents and browser tabs

An agent can use a browser tab you have open, so it can check its own work on
a web page: look at it, click through it, and read its console. It's done with
`bench page`, so it works for Claude, Codex and Antigravity with nothing to
install.

```sh
bench page shot                    # a picture of the page
bench page read                    # the page as text, with a number on what can be clicked
bench page console                 # errors and logs since the last look
bench page click "Add to list"     # or a number from read
bench page type 9 "2 cups flour"
bench page wait "Added"
bench page go /recipes/pancakes
```

While an agent clicks or types, a bar across the tab says who it is and what
it's doing, and what it's about to touch gets an outline with its name.
**Take Over** stops it using the tab and leaves the page as it is (clicking in
the page yourself does the same), and **Stop** interrupts the agent.

Looking works on any page. Before an agent clicks or types, Workbench asks
you in the tab: once per project for local pages like localhost (choose
**Always** and it won't ask there again), and every time for any other site.
Settings, under Agents, lists the projects that said always. Workbench never
types into password, code or card fields.

The question also shows in the agent's own conversation, on this Mac, on a
paired Mac and on the iPhone, so you can answer from wherever you are. From
another device you also see when an agent is using a tab, with **Stop**.

## Editing files

A file tab is a small editor: click in the text and type, then press ⌘S.
Nothing is written until you save. The tab shows "Edited" and a dot while
there are unsaved changes, and closing it or quitting asks first. If Claude
changes the file while you have unsaved edits, yours stay put and a banner
offers **Reload** (take the file on disk) or **Keep Mine**. With no unsaved
edits the tab follows the disk as it always has.

## iPhone companion

Workbench can mirror your sessions to an iPhone over your home network,
Tailscale, or the Workbench relay: read each
conversation as a chat, reply, allow or deny a tool, browse changes and diffs,
and get a notification when Claude needs you or finishes. Turn it on in
Workbench's settings and scan the pairing code with the phone app.

```sh
make phone-install   # builds the phone app and installs it on your iPhone
```

The phone app needs iOS 27. At home it finds the Mac on your network. To
reach it from anywhere, turn on the Workbench relay in Settings > Remote Access (no
account, and the relay can't read what passes through), or sign the Mac in to
Tailscale. The relay's code is in [`relay-live`](relay-live), with how to
host your own.

## Linux servers

`workbench-host` puts a Linux machine in Workbench alongside your Macs: its
projects and Claude Code sessions, from your Mac or iPhone. One command
installs it, one more pairs it. See [docs/linux-host.md](docs/linux-host.md).

## The `bench` command

Every tab Workbench opens has `bench` on its PATH, so you (or Claude, from a
Claude tab) can drive the app from the shell. `bench help` lists every
command, and `bench help <command>` has one command's options and examples.

```sh
# Agents
bench agent "Fix the login crash"     # a new agent on its own branch and worktree
bench agent --issue 412               # an agent that starts from a GitHub issue
bench agent --with codex "Add tests"  # an agent that runs Codex instead of Claude
bench status                          # what each agent is doing, and its pull request
bench send fix/login "Go ahead."      # send a message to an agent (--all for every one)
bench read fix/login                  # the last thing an agent said, in full
bench wait --all                      # wait until the agents stop working
bench stop fix/login                  # interrupt an agent
bench remove fix/login                # remove a finished agent and its worktree
bench sessions                        # this project's past conversations
bench resume 3f2a                     # pick one back up in a new tab

# Automations
bench schedule --every weekday --at 7:00 "Summarize the open pull requests"
bench schedule --every day --at 9:00 --until 2027-01-31 "Check the new crash reports"
bench schedule list                   # your automations, and how the last runs went
bench schedule run "Summarize"        # run one now (also pause, resume, remove)

# Showing things
bench open Sources/Login.swift        # a file in a tab
bench open --diff Sources/Login.swift # its changes (--review for the whole branch)
bench open localhost:3000             # a page in a browser tab
bench artifact new "Settings mockup" # a page an agent writes, in a tab that updates as it saves
bench run npm run dev                 # a command in a shell tab you can see and stop
bench run --shortcut Build            # one of your shortcuts
bench shortcuts                       # your shortcuts, and which are running
bench ports                           # what this project's servers are listening on
bench simulator                       # which agents are using simulators, and who's waiting
bench simulator wait                  # wait for a turn with them (done to finish yours)
bench page shot                       # a picture of the page in a browser tab
bench page read                       # that page as text, with what can be clicked numbered
bench page console                    # the page's errors and logs since you last asked
bench page click "Add to list"        # click something on a local page (or type, wait, go)
bench show fix/login                  # bring an agent or project to the front
bench notify "Tests pass, PR is up"   # a notification on this Mac and your iPhone
bench notify --phone "Deploy done"    # just the phone (or --mac for just the Mac)
bench tailscale-port 8443             # HTTPS port for Tailscale Serve (--reset for 443)

# Where things stand
bench usage                           # how much of your Claude plan is used
bench pr                              # this branch's pull request, checks and deploy

# The project list
bench projects                        # Workbench's projects and agents
bench add ~/Code/thing                # add a folder as a project
bench rename "Recipes"                # rename this project in the sidebar
bench pin                             # pin it (bench unpin to undo)
bench icon logo.png                   # set its sidebar icon (--reset to undo)
bench base develop                    # compare its changes against another branch
```

Agents go by their branch name. Commands act on the project they're run in,
or on another with `--project <name or folder>`, and the ones that report
something take `--json`.

Claude is told about `bench` when Workbench starts it, so you can say "start
three agents on these bugs and tell me on my phone when they're done" and it
just works, no extra explaining needed. One session's message to another is always
marked with where it came from. A session can't answer another's permission
requests, merge, or throw away an agent's unsaved work: those stay with you.

## License

Workbench is open source under the [MIT License](LICENSE).
