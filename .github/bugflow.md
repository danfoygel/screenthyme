# ScreenThyme's notes for bugflow

bugflow (github.com/danfoygel/bugflow) triages bug reports, fixes approved ones and reviews PRs. Each `##` section
below goes into one of its prompts, read from main; `.github/bugflow.json` has the values. CLAUDE.md and PLAN.md stay
the source for how the app works: these notes only say what each step should look at.

## About

ScreenThyme is a family-only iPhone app (Swift 6, iOS 26.4+) with two roles, kid and parent: kids' phones capture
per-app screen time and parents' phones show it and set rules. Bug reports are filed automatically by the app on
family phones. Most PRs are written by Claude Code sessions and merged by Dan, the only developer.

## Triage

- A report's table names who sent it, the phone's role (kid or parent), the screen as `File.swift:line`, the app
  version, the build time, iOS and the monitoring state; the log below it is that phone's recent log.
- Read `code/PLAN.md` for capture, the wake alarm, reconstruction, rules and enforcement.
- No Xcode or phones here: reason from the code and the report.
- Some reports are requests (a kid asking to always allow an app), not code bugs: say so, and what a parent or the
  app would need to do.
- Where the answer is on a phone (which app an alert or item was, what the kid's App Group journal or a parent's
  mirror holds), hand it to the fixer as Devices says, rather than guess. Device logs (`phones.sh logs`) need Dan's
  cable and password: name them as a question for Dan instead.

## Review

- Read the parts of `PLAN.md` the change touches, especially for capture, the wake alarm, reconstruction, rules and
  enforcement. No Xcode, phones or Swift toolchain here.
- Correctness: midnight, day boundaries, time zones, empty data, relaunch mid-operation, races, Swift 6 concurrency.
- CLAUDE.md's Gotchas, for example: registering many DeviceActivity events, `stopMonitoring([])` outside
  `Roller.registerAll`, the monitor extension writing `SharedConfig` or growing large, waiting on
  `FamilyActivityData` without a timeout or during launch,
  stored types changing without a snapshot version bump (and a day-file record type without
  `Snapshot.currentDayFilesVersion`; a newly decoded record type without `Snapshot.rebuildByNameSince`), a shield
  list over 50 tokens.
- Conventions: logic belongs in ThymeKit with Swift Testing tests (say when new logic has none); files added or
  removed need `project.yml`/`xcodegen generate`, never the generated project; a new screen gets `.bugButton(help:)`
  and a `ScreenHelp`; a change to a screen's controls updates its help; a navigation change updates
  `Tools/ScreenMap/build.py`; new kid-side setup or debug controls sit behind `parentControlsOpen`.

## Risk

Rate it high if a mistake in it could plausibly:
- raise a security concern: authentication, Face ID or parent unlock, the family link key or other crypto, tokens or
  secrets, entitlements or permissions, anything a kid could use to get around a rule, block or parent control,
  workflows or build settings;
- corrupt or lose data: what's stored or synced and its format (Codable types, App Group files, the journal,
  uploads, CloudKit records, the parent's mirror, migrations), deleting anything, or stopping capture (the wake
  alarm, registration, the monitor extension);
- affect privacy: what's collected, stored, logged, uploaded or shown, and to whom (location and places, bug
  reports, anything leaving the phone), or personal data in this public repo.
Otherwise low: for example wording, layout, colours, how a screen shows data it already has, or help text.

Read these closely: they don't make a fix high risk by themselves, but a mistake there can still lose data or
weaken a control. `AppModel` and `ScreenThyme/Sync/` (what parents' phones save, and the parent's mirror);
`ThymeCore/Model/` and other Codable types (stored and synced formats: a renamed, removed or retyped stored field, or
a changed enum case, breaks decoding of what's already saved); `ThymeCore/Rules/` (alerts, evaluated on the kid's
phone, where a crash stops capture). A change there that only adds or adjusts helpers a parent's screen reads is low.
The family's places come from Wife360's iCloud container (`Wife360Place`, `ScreenThyme/Sync/Wife360PlaceFetch.swift`):
ScreenThyme reads them and must never write them, and kids' schedules switch modes by them.

## Fix

- Follow CLAUDE.md: XcodeGen, logic in ThymeKit with Swift Testing tests, its Gotchas; read the parts of PLAN.md the
  change touches.
- To see a build's result, look for `grep -E '^\*\* BUILD|error:'`, never `grep BUILD`: the build phases print hundreds
  of `export BUILD_*` lines, and `| head` cuts off the result. Not `name=iPhone 17 Pro`: that Simulator is iOS 26.3,
  below the target.
- Don't install or launch anything on a phone, or run `xcrun devicectl` against phones: Dan does device testing.
  The one exception is pulling device data for triage, read-only, as Devices says.
- In the "Fix ready" comment, **To try it** says which phone (kid or parent), what to do and what to see.
- Screenshots: `Tools/ScreenMap/shot.sh "<taps>" <out.jpg> "<bugflow's simulator>" ["<launch args>"]` from the
  worktree. The launch args add sample data the replayed day lacks, as CLAUDE.md's Commands list them:
  `-addTestGrants`, `-addTestCategories`, `-addTestPolicyChanges`, `-addTestProhibited`, `-addTestOverride` (each with
  the test kid's name, "Leo") and `-addTestRebuild` (no name: the Syncing notice, which also turns `editsBlocked` on).
  If none of them reaches the state (a second test kid, a second scheduled policy, an error), write a `BUGFLOW-SHOT`
  override on the detached HEAD, such as forcing a computed property or adding a record. That's expected, and not a
  reason to open the PR without screenshots. Say in the issue comment which switch would have saved it. To crop or box
  a shot, use plain `python3` with Pillow (not `python3 -I`, which can't see it) or `sips`. There's no ImageMagick.

## Devices

- The family's phones: Dan's (parent) and the kids'. `Tools/phones.sh status` names them (from `CLAUDE.local.md` in
  the main checkout) and says which answer; a report's From and Phone's role rows say whose phone sent it.
- Copy a phone's data with `Tools/phones.sh pull <phone> group` (a kid's App Group: journal, outbox, `items.json`,
  places), `mirror` (a parent's copy of every kid's data) or `app` (the app's Application Support), with
  `--since <the report's createdAt>`. It prints where the copy went, outside the repo, and uses a copy made in the
  last 30 minutes again rather than pulling, unless it's from before `--since` (`--fresh` pulls anyway). Keep the copy
  for the next session (copies older than a day go at the next pull), and say in the "📱 Device data" comment how old
  the data was: `pull` says it.
- Read it with `thyme-inspect` (CLAUDE.md's Commands): ids get their names. No throwaway scripts. For a limit (why it
  ran out, or didn't, or why a grant didn't raise it), start from `thyme-inspect limits <group>`, and
  `thyme-inspect samples` for one app's samples; a question they can't answer gets a new subcommand, not a package in
  a temp folder.
- A phone that's asleep, locked or off Wi-Fi (4016, "unavailable", "not answering") counts as not reached: say so,
  don't wait or poll. Never `install`, `launch` or `logs`, and nothing else that writes to a phone or needs Dan's hands.

## Ship

- Merging main: if this branch bumped `FamilyData.Snapshot.currentVersion`, keep main's value + 1; give a PLAN.md
  section that collides with main's a new place (new subsections aren't numbered).
- `xcodegen generate` only when files were added or removed or `project.yml` changed.
- No phone install: bugflow's app updates install main on the phones once the PR is merged. To try a branch on a phone
  before that, `Tools/phones.sh install <phones>` (never `--launch` on a kid's phone unasked).

## Audit

For the weekly audit (`.github/workflows/audit.yml`, bugflow's audit), whose issues are public in this repo. Its
findings are issues Dan reads and has fixed, so each one has to be real, specific and worth his time.

- What's worst for this app: a kid getting uncounted use, use hidden inside an Always Allowed app or category, or use
  counted as something else; parents' controls a kid's phone can reach without a parent; a missed or wrong alert;
  lost or corrupted usage history; family data leaving the family's iCloud (bug reports included).
- Read first: CLAUDE.md, PLAN.md for the parts you're checking, and SECURITY.md, the published review of how a kid
  could get around the app. Its open tasks are known: don't file them again, unless the code has made one worse or
  a struck-out one has come back (then say which).
- Cover `ThymeKit/Sources/`, `ThymeBugs/`, `Shared/`, `ScreenThyme/` (not `Debug/`), the four extensions
  (`ThymeMonitor/`, `ThymeReport/`, `ThymeShield/`, `ThymeShieldAction/`) and `project.yml`. Skip `ThymeMac/` (the
  Mac spike), `Tools/`, `ScreenTour/` and tests. Go area by area: capture (ThymeMonitor, the ladder, the
  journal, reconstruction); enforcement (shields, rules, the Enforcer, one more minute); the nearby link and pairing;
  sync, sharing and storage; Places; the parent's screens.
- iOS and Screen Time limits are not bugs (what Apple's per-app data does and doesn't hold, extension memory, data
  access rules); PLAN.md says which ones the app works around.
- Severity. High: a way around the app's limits or controls a kid could find, family data leaving the family, or lost
  usage history. Medium: wrong totals, alerts or rules a parent would notice, or a real battery cost. Low: minor but
  real.
- The issues are public: keep to the Privacy section below, and name the weakness, not a recipe a kid could follow.

## Privacy

No names of kids or other family members, usage figures, device UDIDs, phone numbers, emails or locations, and no
screenshots, quotes or log lines from a report. Describe problems in neutral terms ("on a kid's phone", "the
parent's day view").
