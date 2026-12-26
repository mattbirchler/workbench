# Antigravity in Workbench

Workbench runs Google's Antigravity CLI (`agy`, which runs Gemini) in the same tabs it runs Claude Code in, with the same chat, cards and shortcuts. It is offered on a Mac that has `agy` installed. Settings > Agents > Coding Agents has the switch, which agent new tabs run, the plugin, and the command Antigravity tabs start with.

**Status: beta.** Workbench is built for Claude Code, and Claude Code is what setup asks for. Antigravity is offered beside it and marked Beta in setup and Settings.

## How it works

- Workbench starts `agy` in a terminal tab. `agy` takes no hooks for a single launch, so Workbench installs a small plugin at `~/.gemini/config/plugins/workbench`, and only when you say so: from Settings, or from the prompt an Antigravity chat shows until it's there. The plugin does nothing outside Workbench tabs, ignores subagent hook events so they never hijack the main conversation, and Settings removes it.
- Workbench also passes a per-session `--settings` file (`antigravity-settings.json`, never saved to `agy`'s own settings) with a lightweight `title` command (preserving any `title` command you configured yourself). That keeps the window title, tab title, and `bench status` showing the conversation's title, switches the chat immediately on `/clear`, `/resume`, or `/fork`, and updates the model and effort pill immediately on `/model` and `/effort`.
- `agy` has no hook for asking permission or for quitting. While it works, Workbench reads the tab's screen once a second for an approval or question prompt, and checks the tab's processes when `agy`'s footer leaves the screen.
- It reads your conversations in `~/.gemini/antigravity-cli` (both `conversation_summaries.db` and `history.jsonl`) and writes nothing there, with one exception: `agy` saves every conversation, so the one a recap or task split makes is removed again afterwards.
- One account: the one `agy` is signed in to.
- All agent-specific code is in `Bench/Agents/Antigravity` and `BenchKit/Sources/BenchKit/AntigravityTranscriptFormat.swift`. `ProviderLeakTests` fails if anything else names it.

## What works

Starting, resuming and past sessions (with conversation titles and `-i` / worktree sessions). Working, waiting and done states (including keeping the tab working while async subagents or background tasks run). The chat with commands, file changes, single and multi-edit diffs, compaction boundaries, user-facing plan artifacts, and images. Allow and deny for commands, file edits, and new file creations. The folder trust prompt as a card. Its multiple-choice questions (`ask_question`) as cards, answered from the chat or the phone. Live subagent progress in the right sidebar, chat bar, and inline cards. Models, effort, and accurate 1M context windows. Permission modes (and `usageIndicators` compatibility). Compact and Clear from the chat's menu, plus Antigravity-specific slash commands and `/status`. Recaps and task splitting through `agy -p` when Antigravity is your default agent. Agents on a branch, and `bench agent --with antigravity`. Token totals in spend. Plan limits from `agy usage` in the sidebar's rings while an Antigravity tab is in front.

## Artifacts

Antigravity has no artifacts of its own, so its bench note tells it to make pages with `bench artifact new` when you ask for a mockup, explainer, report or plan. The page is an HTML file in `.bench/artifacts/` that opens in a Workbench tab, reloads each time Antigravity saves it, and shows in the Artifacts tab marked "by Antigravity". The iPhone app has the same tab, updates it on each save, and opens the page by itself when you're in the chat that made it. The note reaches it through the plugin's SessionStart hook, so it needs the Workbench plugin installed.

## What doesn't yet

- Side questions (`/btw`). `agy -p "/btw ..."` isn't supported in print mode, and `/btw` only works in its terminal.
- Queued messages aren't shown in the chat. `agy` writes nothing about them until they're sent.
- Costs. Spend shows tokens only.
- Picking the agent when starting a session from the phone. It uses the Mac's default.

## Testing

Fixtures were recorded from `agy` 1.5.27 and 1.5.30: conversations in `BenchKit/Tests/BenchKitTests/Fixtures/antigravity`, screens in `BenchTests/Screens/antigravity`, with the account's email and plan removed. Hooks only fire when signed in, so a live run needs a real `~/.gemini`: install the plugin, test, then `agy plugin uninstall workbench`.
