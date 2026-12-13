# The new iPhone and iPad app (BenchNext)

A rebuild of the companion app, kept beside the current one until it can
replace it. The target is `BenchNext` in `project.yml`, shown on the
Home Screen as "Workbench Next", bundle id `$(BENCH_BUNDLE_PREFIX).BenchNext`.
The plan and its progress live in the plan artifact.

## What it needs from the Mac

The new app speaks the sync protocol in [sync-protocol.md](sync-protocol.md),
which only Macs built from this branch (or later) offer. A Mac running an
older Workbench can't pair with it. The old protocol stays on the Mac for
the current app, unchanged.

To pair: Workbench on the Mac, Settings, Remote Access, choose "Version 2.0
or later", then scan the code. Settings shows one code at a time, for 1.x or
for 2.0. Paired devices are listed below it and can be removed there.

## Layout

- `BenchNext/Sync`: the device key (Secure Enclave on a phone) and the demo
  Mac adapter. The connection itself is `MacLink` in BenchKit.
- `BenchNext/Store`: the GRDB database (`AppDatabase`), one `MacState` per
  Mac (the sync store plus the outbox), and `AppModel` across Macs.
- `BenchNext/Screens`: laid out as the Mac's window is. Home is the
  Mac's sidebar (`HomeView`): Overview, then the projects in the Mac's
  sections. A project (`ProjectScreen`) has the Mac's tab row with the
  open session under it, and the plus opens the New Tab page
  (`StartPage`). The right-hand panel is `InspectorScreen` (Changes,
  Files, Artifacts). Start has the New Agent sheet, Brain Dump and the
  ticket picker. Then Overview, Search, Settings and pairing. On an iPad
  the sidebar stays beside the open project (`AppShell`); on an iPhone it
  is the first screen.
- `BenchNext/Shared`: compiled into the app and the widget extension.
- `BenchNextWidgets`: widgets and the Live Activity. It shares
  `BenchPhoneWidgets/DashboardViews.swift` with the current app.

## Testing

- `BENCH_DEMO=1` starts with the demo Mac.
- Debug only: `BENCH_PAIR_URL` pairs at launch, `BENCH_OPEN_URL` opens a
  `workbench-next://` link, `BENCH_TAB` picks a screen (`home`,
  `overview`, `settings`, `search`), `BENCH_OPEN_PROJECT` opens a project
  by name, and
  `BENCH_DEMO_GLANCE=1` lets the demo fill the widgets and Live Activity.
- A Debug Mac test copy with `BENCH_TEST_COMPANION_PORT` set writes a fresh
  pairing link to `<support>/test-enroll-url` at launch and after each
  pairing. Codes last 2 minutes.
- `bench-sync-probe` (BenchKit) speaks the protocol from the command line.
- Device builds need the App Store Connect API key for signing from the
  command line: pass `-authenticationKeyPath`, `-authenticationKeyID` and
  `-authenticationKeyIssuerID` with `-allowProvisioningUpdates`.

## Not done yet

- Push notifications and the mailbox for a sleeping Mac need the push
  service to know the new bundle id and the device-key pairing. Until then
  the app checks in with background refresh and posts local notifications,
  and the Live Activity updates only while the app runs.
- Golden and performance tests for the chat list.
- Store assets and field signals.

## Switching over

1. TestFlight: `fastlane beta_next` builds the BenchNext target under the
   current app's bundle id and name (`BENCH_NEXT_ID`, `BENCH_NEXT_NAME` in
   `Config/Signing.xcconfig`) and uploads it as version 2.0 of the current
   app, so a tester's 1.x is updated in place. Notes are in
   `fastlane/whattotest-next.txt`. Built from Xcode it is still its own
   app, "Workbench Next", beside 1.x.
2. Once push works and the beta has run for a few weeks, move the code
   into the current app's target and bundle id as version 2.0, so people
   update in place and keep their notification settings.
3. The current app's pairings move over by themselves (`OldAppPairings`,
   `AppModel.moveFromOldApp`). The new app reads the 1.x keychain item,
   which is its own once it ships under the 1.x bundle id, and reachable
   through the 1.x keychain group in its entitlements while the two ship
   side by side. For each Mac it sends the old token as the enrollment
   code and gets its own device key. A Mac that can't be reached stays
   "waiting" and is tried again each time the app opens; one whose code
   has changed needs a scan. `BENCH_OLD_PAIR_URL` (Debug) stands in for
   the 1.x app's pairings. Settings, saved conversations and queued
   prompts from 1.x don't move: only the Macs.
4. Remove the old protocol from the Mac a release or two after 2.0.
