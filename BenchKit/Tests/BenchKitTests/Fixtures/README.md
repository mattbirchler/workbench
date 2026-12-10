# Recorded sessions

Real sessions, recorded from the agent's own CLI in a throwaway project,
for the tests that pin how Workbench reads them (`*GoldenTests`).

- `claude/tools.jsonl`: one prompt run with `claude -p`. Covers a to-do
  list, Read, Edit, Write, Bash (one that fails), Grep, Glob and a subagent
  (its own transcript is in `claude/tools/subagents`).
- `claude/interactive.jsonl`: typed into the terminal app. Covers a `!`
  shell run, `/context`, a question picker, a permission prompt, a queued
  message, an interrupt, and `/compact`.
- `claude/hooks/*.jsonl`: every hook payload from those two sessions, one
  per line, in the order they fired. `parallel-questions.jsonl` has hook
  payloads only: Claude asking two AskUserQuestion calls in one message in
  plan mode, both answered in the terminal (BIR-696).

- `antigravity/tools.jsonl`: one prompt run with `agy -p` (1.5.27). Covers
  reading, editing and writing a file, and shell commands, one that fails.
  `tools-quoted.jsonl` is the same conversation from `agy`'s other copy
  (`transcript.jsonl`), where each argument is JSON inside a string.
- `antigravity/simple.jsonl`: two turns with no tools asked for, the second
  resumed with `-r` on another model. Has a note from the system and the
  model's thinking.
- `antigravity/interactive.jsonl`: typed into the terminal app. Covers a
  command that was approved and one that was turned down with Escape.
- `antigravity/denied.jsonl`: sent from Workbench's chat with its plugin
  installed, so it has the note the plugin hands over. Covers a command
  turned down with the question's "No" and one left running in the
  background.
- `antigravity/questions.jsonl`: three `ask_question` calls in one
  interactive session (1.5.28): two questions answered with a write-in and
  two checked options, one lone single choice, and a multi-select with a
  write-in followed by a skipped question. The bench note is replaced.
- `antigravity/steps.jsonl`: one prompt run with `agy -p` (1.5.27), asked
  to keep a list of steps. Covers `update_steps`, its task list, from the
  first step under way to all of them done.

The Antigravity ones are `transcript_full.jsonl` as written, with the
project's path replaced by `/Users/me/fixture-app`.

Each Claude transcript went through `scripts/trim-claude-fixture.py`, which drops
the bookkeeping the app never reads and anything naming an account.

The expected results are in `../Goldens` (and `BenchTests/Goldens` for the
Mac app's readers). After a change that is meant to alter them, write them
again with `BENCH_RECORD_GOLDENS=1 swift test` (or the same variable as
`TEST_RUNNER_BENCH_RECORD_GOLDENS=1 make test`) and read the diff.
