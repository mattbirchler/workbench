# Antigravity in Workbench

Workbench runs Google's Antigravity CLI (`agy`, which runs Gemini) in the same tabs it runs Claude Code in, with the same chat, cards and shortcuts. It is offered on a Mac that has `agy` installed. Settings > Agents > Coding Agents has the switch, which agent new tabs run, the plugin, and the command Antigravity tabs start with.

**Status: beta.** Workbench is built for Claude Code, and Claude Code is what setup asks for. Antigravity is offered beside it and marked Beta in setup and Settings.

## How it works

- Workbench starts `agy` in a terminal tab. `agy` takes no hooks for a single launch, so Workbench installs a small plugin at `~/.gemini/config/plugins/workbench`, and only when you say so: from Settings, or from the prompt an Antigravity chat shows until it's there. The plugin does nothing outside Workbench tabs, and Settings removes it.
- `agy` has no hook for asking permission or for quitting, and sets no window title. So while it works, Workbench reads the tab's screen once a second for an approval question, and checks the tab's processes when `agy`'s footer leaves the screen.
- It reads your conversations in `~/.gemini/antigravity-cli` and writes nothing there, with one exception: `agy` saves every conversation, so the one a recap or task split makes is removed again afterwards.
- One account: the one `agy` is signed in to.
- All agent-specific code is in `Bench/Agents/Antigravity` and `BenchKit/Sources/BenchKit/AntigravityTranscriptFormat.swift`. `ProviderLeakTests` fails if anything else names it.

## What works

Starting, resuming and past sessions. Working, waiting and done states. The chat with commands, file changes and diffs. Allow and deny for commands and file edits. The folder trust prompt as a card. Its multiple-choice questions (`ask_question`) as cards, answered from the chat or the phone: the hook says what it asks, and its picker on screen says it's waiting. Models and effort. Permission modes. Recaps and task splitting through `agy -p` when Antigravity is your default agent. Agents on a branch, and `bench agent --with antigravity`. Token totals in spend. Plan limits from `agy usage` in the sidebar's rings while an Antigravity tab is in front.

## What doesn't yet

- Side questions. `agy` can't answer in a copy of a conversation, and its `/btw` only works in its terminal.
- Queued messages aren't shown in the chat. `agy` writes nothing about them until they're sent.
- Compact and Clear from the chat's menu.
- Pictures attached to a message.
- Subagents as a list.
- Costs. Spend shows tokens only.
- `bench status` names an Antigravity session by its command line, since `agy` sets no title.
- Picking the agent when starting a session from the phone. It uses the Mac's default.

## Testing

Fixtures were recorded from `agy` 1.5.27: conversations in `BenchKit/Tests/BenchKitTests/Fixtures/antigravity`, screens in `BenchTests/Screens/antigravity`, with the account's email and plan removed. Hooks only fire when signed in, so a live run needs a real `~/.gemini`: install the plugin, test, then `agy plugin uninstall workbench`.
