# When the keyboard takes over Workbench chat

Device Hub study · December 19, 2026 · BenchPhone Debug at `a7f35b3a` · iOS 27.3 simulators

> This study records the original layout. The follow-up implementation opens the checklist in a sheet, sizes the composer to the space above the keyboard, and adds an expanded editor and compact permission replies. Source links below point to the version tested.

**Keep the reply controls above the keyboard and put the full checklist in a separate, scrollable view.** Five short steps can hide Send on the Duo. Sixteen can hide both the editor and the button that closes the list. A smaller font or a shorter draft limit alone would still leave the empty composer vulnerable.

| Progress only | Five steps expanded | Sixteen steps expanded |
|---|---|---|
| ![Two draft lines and Send above the keyboard](closed.jpg) | ![The keyboard covers the bottom controls](expanded.jpg) | ![Only the middle of the checklist and keyboard remain](stuck.jpg) |
| Send fits. No complete conversation line fits. | The progress row is still reachable. Tapping it again restores Send without leaving the draft. | Dragging the rows did not reveal the disclosure, draft or Send. The side rail was still present. |

## Where the space goes

I tested both a numbered list **inside the message** and the agent's **live checklist above it**. The two grow independently. On the closed Duo (466 × 678 pt), before the keyboard appeared, I measured the distance from the bottom of the tabs to the top border of the checklist in the Recipes session. These are rounded screenshot measurements at 3×, including the gap above the card, so they slightly overstate usable reading room.

| Draft during work | Progress only | Five steps expanded |
|---|---:|---:|
| Empty | 338 pt | 185 pt |
| 458 characters, 10 numbered requests | 202 pt | 49 pt |

Expansion took about 153 pt. The populated composer, including the queue explanation and Stop, took another 136 pt. Together they consumed **about 86%** of the original gap. The keyboard then began near y=374, leaving roughly 238 pt below the normal tab row at y=136. The expanded card alone was about 214 pt high. Adding the 10 pt gap and 18 pt of outer padding already exceeds that 238 pt, before allowing anything for a message. SwiftUI compresses and shifts the content, so this arithmetic explains the pressure, not the exact final frames.

## What I could and couldn't do

| Test | Observation | Consequence |
|---|---|---|
| Closed Duo, completed dark-mode session, no card | The same draft showed about five lines above the keyboard, Send and one line of the previous response. | Long text alone makes it hard to refer back. I could still edit. |
| Closed Duo, Recipes | Even an empty field with five rows expanded lost its bottom controls on focus. With sixteen, the controls were clipped even with the keyboard hidden. Earlier completed steps eventually rolled up. | Waiting for progress can change the layout under the user's finger. The worst time to expand is early in a long task. |
| Open Duo, [wide](wide.jpg) (951 × 669 pt) | The expanded list and draft used nearly all the transcript area before typing. With the keyboard up, only one complete draft line and the top of Send were visible. | Extra width buys little when each todo or numbered request starts on a new line. |
| Open Duo, [tall](tall.jpg) (669 × 951 pt) | After rotating with the caret in request 5, Send and several lines returned. The tabs and checklist still left no full line of chat between them. | Turning the phone can recover editing without recovering the context needed to reply. |
| [Partly folded](partial.jpg) | After changing pose with the keyboard up, the draft line overlapped the working note. | The caret and text were hard to read. Retest this transition separately from a fresh launch. |
| iPhone 18 Pro (402 × 874 pt) | With five rows, Send and about two draft lines fit, with no clear transcript line. With [sixteen](pro16.jpg), the editor was below the keyboard and the tabs collided with the status area. | The same failure occurs on a conventional iPhone. The Pro kept the collapse row visible in the captured state. |
| Closed Duo, [Reply instead](reply.jpg) | The Website permission card kept the command and Allow/Deny in place. Focusing the reply left roughly one complete draft line and a partially covered Send. | The alternative to approving is harder to use than the approval itself. No decision was submitted. |
| Changes → ShoppingList.swift → Back twice | Side navigation worked. On return, after a system typing tip, the keyboard obscured the composer until hidden. The text reappeared. | Treat this as a focus/keyboard regression candidate. The tip and seeded draft make it unsuitable as proof of draft loss or persistence. |

Turning the **closed** simulator sideways left the app portrait-oriented. The generated iPhone settings specify portrait in [project.yml](https://github.com/mattbirchler/workbench/blob/a7f35b3a/project.yml#L370). The two useful inner layouts were observed by opening and turning the simulator. The dimensions above refer to the visible content orientation.

## Why these states fail

* [SessionView](https://github.com/mattbirchler/workbench/blob/a7f35b3a/BenchPhone/SessionView.swift#L189) pins a stack below the transcript. The header and [40 pt tab strip](https://github.com/mattbirchler/workbench/blob/a7f35b3a/BenchPhone/ProjectTabRow.swift#L68) are reserved above it, even for one tab. The [scroll gesture that dismisses the keyboard](https://github.com/mattbirchler/workbench/blob/a7f35b3a/BenchPhone/SessionView.swift#L557) belongs to the transcript. When that area vanishes, there is little surface left to start the gesture.
* [ChecklistBar](https://github.com/mattbirchler/workbench/blob/a7f35b3a/BenchPhone/SessionView.swift#L1223) puts every displayed step **above** its only disclosure button. Its expansion preference is shared through AppStorage. [ChecklistRows.trimmed](https://github.com/mattbirchler/workbench/blob/a7f35b3a/BenchKit/Sources/BenchKit/UI/ChecklistViews.swift#L82) only removes older completed items on lists over eight. Pending items have no height limit or independent scroll area. Long titles could truncate even in the expanded state.
* The [editor](https://github.com/mattbirchler/workbench/blob/a7f35b3a/BenchPhone/SessionView.swift#L1933) chooses a ceiling of six or fourteen lines from horizontal size class. These are ceilings, not guarantees. Actual compression depends on the rest of the stack. [Typing while busy](https://github.com/mattbirchler/workbench/blob/a7f35b3a/BenchPhone/SessionView.swift#L2124) adds an explanation and moves Stop into that row. Working state also appears in the header, tab and checklist.
* [Reply instead](https://github.com/mattbirchler/workbench/blob/a7f35b3a/BenchPhone/SessionView.swift#L211) focuses the editor without reducing the permission card. Page activity, side answers, attachments and suggestions can also take space. Those combinations are risks inferred from code and still need tests.

## Fix order and acceptance tests

1. **Protect the edit path first.** Reserve the keyboard-safe bottom row for Send, Stop when available, and a visible way to dismiss the keyboard. Keep the caret fully visible. During editing, reduce progress to one tappable count and current step. Open all steps in a scrollable sheet with a fixed close control and the active step initially visible. Restore focus, selection and the prior reading position on close. Keep temporary collapse separate from the saved preference.
2. **Give the transcript room.** Measure remaining height after safe areas and keyboard changes. On a short screen combine the project and current tab, keep New Tab accessible, and show queue state once. Cap inline growth using available height and text metrics. Aim for two editable lines and three complete transcript lines at default text size. Offer a full-screen editor for reviewing a long message, sharing the draft, selection, attachments and send semantics. When space runs out, prioritize the caret and actions.
3. **Apply the same rule to decisions.** On Reply instead, show a compact pending-request summary and a way back to the full command and explicit choices. Never answer on focus, dismissal or rotation. Keep the complete command accessible before approval.
4. **Test transitions, including the reverse direction.** Type and paste, edit a middle line, expand before and after focus, fold and rotate both ways, then visit a diff and return. Try 0, 5, 8, 9, 16 and 30 steps, wrapped labels, few and many completed items, working → done, and larger text. Verify control frames against the keyboard and safe area, then tap them in demo mode. Accessibility labels alone remained present for some covered controls.

## Reproduction

Build the phone target with `make phone` and start the simulator in Device Hub. Set `UDID` to its identifier. For the five-step case, run the following from the repository root.

```sh
xcrun simctl install "$UDID" build/Build/Products/Debug-iphonesimulator/Bench.app
SIMCTL_CHILD_BENCH_DEMO=1 SIMCTL_CHILD_BENCH_OPEN_PROJECT=Recipes \
  xcrun simctl launch --terminate-running-process "$UDID" me.birchtree.BenchPhone
```

Paste the text below into the field or launch with `SIMCTL_CHILD_BENCH_CHAT_DRAFT` set to it. Show the software keyboard, tap the progress row and compare both states during a working turn. Leave the checklist launch preference unset for interactive trials. For the comparison, use `dark-mode` and `Website` as project names. The demo advances automatically.

```text
Please check the shopping list on a small phone before shipping. Try the following cases:
1. Add two recipes with shared ingredients.
2. Double the serving size.
3. Remove the first recipe.
4. Check off the remaining groceries.
5. Turn off the network and edit a quantity.
6. Rotate the phone while editing.
7. Reopen the project and compare the result.
8. Add tests for missing units.
9. Keep the release notes short.
10. Show me the diff before committing.
```

For the 16-step stress build I appended eleven titles to the demo's [five sample rows](https://github.com/mattbirchler/workbench/blob/a7f35b3a/BenchKit/Sources/BenchKit/UI/DemoServer.swift#L409), leaving the layout code unchanged. Use mostly one-line titles with two to three longer ones, such as “Check the shopping list on a small screen with long ingredient names and different quantities”. Capture early in the turn while most are pending. The temporary fixture was removed and the normal build verified again.

These are simulator observations at the existing text settings. I tested paste and used the seeded draft for repeatable comparisons. I did not test physical reach, sustained typing, live agent delivery, dictation, VoiceOver or larger text. No production behavior changed.
