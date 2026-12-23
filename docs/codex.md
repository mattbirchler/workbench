# Codex in Workbench

Workbench runs OpenAI's Codex in the same tabs it runs Claude Code in, with the same chat, cards, shortcuts and phone app. It is offered on a Mac that has `codex` installed. Settings > Agents > Coding Agents has the switch, which agent new tabs run, and the command Codex tabs start with.

**Status: beta.** Workbench is built for Claude Code, and Claude Code is what setup asks for. Codex is offered beside it and marked Beta in setup and Settings.

## How it works

- Workbench starts `codex` in a terminal tab and passes its hooks on the command line (`-c hooks.…`). It never writes to `~/.codex`. It reads your sessions there, and the starting effort from `config.toml`.
- A model provider of your own in `config.toml` (`model_provider` naming a `[model_providers.…]` table, such as a company gateway or a local server) works without an OpenAI sign-in. Workbench shows Codex as ready, with the provider's name where the plan would be. Recaps, reviews and other background questions leave your settings out, so Workbench hands them that one provider, and reads the variables its `env_key` and `env_http_headers` name from your shell, since an app opened from the Finder doesn't have them. The values are kept in memory only. A provider with `requires_openai_auth = true` still needs the sign-in.
- Codex asks you to trust the hooks the first time ("Hooks need review"). The chat shows that as a card. Without them Workbench can't tell what Codex is doing.
- All agent-specific code is in `Bench/Agents/Codex` and `BenchKit/Sources/BenchKit/CodexTranscriptFormat.swift`. `ProviderLeakTests` fails if anything else names it.

## What works

Starting, resuming and past sessions. Working, waiting and done states. The chat with commands, file changes and diffs. Allow and deny for commands. The folder trust and hook review prompts as cards. Model and effort switching (for the session only). Compact and Clear. Side questions. Recaps and task splitting through `codex exec` when Codex is your default agent. Agents on a branch, and `bench agent --with codex`. Token totals in spend. Plan limits in the sidebar's rings while a Codex tab is in front.

## Moving a chat between agents

The model list in the chat ends with "Continue in", which has a button for each other agent you have turned on. `/handoff codex` does the same. Workbench writes the conversation to `.bench/handoffs/` in the project (everything said, plus a line for each command run and file changed; it's ignored by git) and opens a new tab beside the old one. That tab's first message tells the new agent to read the file and say where things stand. It doesn't need anything from the old agent, so it works when that agent is out of its usage limit. The old tab stays as it was.

## Artifacts

Codex has no artifacts of its own, so its bench note tells it to make pages with `bench artifact new` when you ask for a mockup, explainer, report or plan. The page is an HTML file in `.bench/artifacts/` that opens in a Workbench tab, reloads each time Codex saves it, and shows in the Artifacts tab marked "by Codex". The iPhone app has the same tab, updates it on each save, and opens the page by itself when you're in the chat that made it.

In the default `workspace-write` sandbox, `bench` itself needs your approval, since it hands requests to Workbench through a folder outside the project. That's true of every `bench` command. Codex asks to run it outside the sandbox, and the chat shows that as a card. Writing the page afterward needs no approval, because the file is inside the project.

## What doesn't yet

- Codex's own multiple-choice questions and plans: answer those in the terminal.
- Queued messages can't be taken back or sent early. Codex has no key for it.
- Permission modes can't be switched from the chat.
- Pictures attached to a message.
- Subagents as a list.
- Costs. Spend shows tokens only.
- Picking the agent when starting a session from the phone. It uses the Mac's default.

## Testing

Fixtures were recorded from Codex 0.172: session files in `BenchKit/Tests/BenchKitTests/Fixtures/codex`, screens in `BenchTests/Screens/codex`. `scripts/trim-codex-fixture.py` trims a new recording and removes account ids.
