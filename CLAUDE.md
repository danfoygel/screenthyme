# ScreenThyme

Family-only iPhone app: kids' phones capture per-app screen time (a Screen Time threshold alarm wakes the extension every minute of use; it reads Apple's per-app hourly data, iOS 26.4 data access); parents' phones show it within a minute or two. One app, two roles (kid / parent). The design, platform constraints and spike plan are in `PLAN.md`; read it before changing capture or reconstruction.

## Project layout

```
project.yml          XcodeGen spec — source of truth for the Xcode project
ThymeKit/            local Swift package, product ThymeCore: pure logic, no Apple Screen Time/CloudKit imports
  Model/             records (Kid, TrackedItem, UsageFire, UsageSample, Heartbeat, AlertRecord, Rule, Ping, LadderEpoch,
                     PhoneBuild, ParentPhone), DayKey
  Ladder/            RollingLadder (the 1-minute wake alarm), EventName encoding
  Journal/           append-only JSONL with flock + fsync, upload ledger; DayRecordFile (a parent mirror's kid-day files)
  Reconstruction/    total fires + samples → in-use minutes, per-app blocks and totals, live status;
                     InUseStrip: the Timeline's Phone in use row, the sum of the app bars drawn
  Enforcement/       EnforcementPlanner (what's blocked now), LimitGoals: a limit's goal, its adapted limit and history
                     (PLAN.md "Adaptive goals"), BreakTracker, LimitWarning
  Rules/             RuleEngine (kid-side alerts), HealthEvaluator (parent-side)
  Alerts/            AlertFeed: the parent's Alerts screen's parts and what's new in each (AlertSeen)
  KidPage/           a kid's page: DayAxis (its hours), PolicyBand (what applied when) (PLAN.md "A kid's page")
  KidCard/           a kid's card on the Kids screen: LimitMeter, RecentUse (the last hour), UpNext, CardRows (PLAN.md "The Kids screen")
  Details/           AppDetails: one app's groups, lists, Downtime, limits, use and requests (its details screen)
  Link/              nearby link protocol: LinkKey (family secret), LinkSession (hello, AES-GCM frames), LinkBundle
  Energy/            EnergyLedger: our processes' daily energy from kernel counters (sampled by Shared/Energy)
  Places/            Place, PlaceEvent, PlaceStays, LocationDay, VisitClusters: geofences and visits → stays → use by
                     place; Wife360Place, PlaceAliases, FencePlan: the places from Wife360, the nearest fenced (PLAN.md §19)
  Schedule/          Schedule: a kid's modes, their times and geofences, the mode now (PLAN.md "Schedule and modes")
  Mac/               MacUsage: a Mac's front-app spans → samples and fires (the Mac spike, PLAN.md §20)
  Sync/              SyncTiming: a family fetch's timing per page, for the app's sync log
  BugReport/         the family's GitHub repo and token for bug reports (IssueTracker)
  Replay/            Trace, retarget/schedule, synthetic traces and scenarios; Inspection, LimitReport (thyme-inspect)
ThymeBugs/           local Swift package, app only: ScreenThyme's BugFiler settings (BugReports), the old queue's migration.
                     Apart from ThymeKit so ThymeKit never needs the private BugFiler
Shared/              compiled into the app AND the monitor extension: App Group files, SharedConfig, CloudKit records, Uploader
ScreenThyme/         app target: App/ (model, delegates), Sync/ (zone, share, fetch, local mirror), Nearby/ (local link), Kid/, Parent/, Components/, Debug/
ThymeMonitor/        DeviceActivityMonitor extension: journal → sample (≤3 s) → rules → roll → ≤3 s upload. Keep it small (~6 MB limit)
ThymeReport/         DeviceActivityReport extension (ExtensionKit): Apple's own numbers, kid phone only (reads the App
                     Group, can't write it)
ThymeShield/         ShieldConfiguration extension: the block page (reads the App Group; can't write it)
ThymeShieldAction/   ShieldAction extension: "Ask for more time" notes what was blocked and opens ScreenThyme;
                     "One more minute" runs the Enforcer itself (PLAN.md §15.5)
ThymeMac/            Spike (PLAN.md §20): macOS menu bar app tracking the front app, uploading as a test kid
ScreenTour/          UI test, Simulator only: the screen map's screenshots
Tools/ScreenMap/     the screen map (kid and parent screen flows, published to GitHub Pages); see its README
Tools/OwnApps/       build phase: names and icons of the family's own apps (~/Dev/*/project.yml, not in the App Store)
Tools/BugPush/       BugFiler's workflow for the bug repository: tells the reporter's phone an issue was closed, fixed or not; see its README
Tools/BugPictures/   one-off: re-uploads pictures old reports committed under reports/ as user-attachments, so the app shows them
Tools/MirrorSwipe/   Mac helper app: scrolls a real phone through iPhone Mirroring (below)
Tools/phones.sh      the family's phones: install, pull, launch, logs, status (below)
Tools/githooks/      git hooks (core.hooksPath): no conflict markers, family names or UDIDs in commits or branch names
Tools/claude/        Claude Code's SessionStart hook (.claude/settings.json); shipping is bugflow's `/bugflow:shipit`
```

- **`ScreenThyme.xcodeproj` and the Info.plist / .entitlements files are generated and git-ignored.** Change `project.yml`, then `xcodegen generate`. Run it after adding or removing files.
- Logic belongs in ThymeKit with Swift Testing tests; the app targets are thin.
- The monitor extension reads `SharedConfig` (App Group `config.json`) on every fire and never writes it; the app owns it.
  Rules live in `rules.json`, which both write (`KidSync.saveRules`, under a lock).

## Identifiers

| | |
|---|---|
| App / extensions | `com.danfoygel.screenthyme`, `.monitor`, `.report`, `.shield`, `.shieldaction` |
| App Group | `group.com.danfoygel.screenthyme` |
| iCloud container | `iCloud.com.danfoygel.screenthyme` (CloudKit; zone `Family`) |
| Signing team | `ZVU48K8YCD`, automatic signing, development builds only (no Family Controls distribution entitlement) |
| Deployment target | iOS 26.4; Swift 6 language mode (toolchain: Xcode 27.2, Swift 6.4.2) |
| Devices | The parent's iPhone 17 and the kid's iPhone SE (child account); their UDIDs are in `CLAUDE.local.md` (git-ignored) |

## Commands

```bash
xcodegen generate
(cd ThymeKit && swift test)                       # unit tests, run on the Mac
(cd ThymeBugs && swift test)                      # bug reports' settings and migration (fetches the private BugFiler)

# Compile check (ARCHS=arm64 matches bugflow's verify, so the build folder stays warm). Not `name=iPhone 17 Pro`: that Simulator is iOS 26.3, below the target. For a Simulator to run,
# use "iPhone 18 Pro" (iOS 27.2 only); "iPhone Air" and "iPhone 17" exist on 26.3 too.
xcodebuild -project ScreenThyme.xcodeproj -scheme ScreenThyme \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build ARCHS=arm64 build

# The phones, named as in CLAUDE.local.md ("all", "parent", "kids" or a name). install refuses a branch behind
# origin/main, builds once, retries asleep phones for 3 minutes, one install at a time across worktrees.
Tools/phones.sh status
Tools/phones.sh install all [--launch]           # not --launch on a kid's phone unless asked: it takes over the screen
Tools/phones.sh pull <phone> [group|mirror|app] [--since <report's createdAt>] [--fresh]
                                                 # prints the copy's directory (private): one made in the last 30 min,
                                                 # and not before --since, is used again; kept a day for later sessions
Tools/phones.sh launch <phone> -- -addTestRules <kid name>
Tools/phones.sh logs <phone> [minutes]           # sudo log collect: needs a cable and Dan's password, so run it in a terminal tab

# Read what pull copied, with the app's own types (no throwaway Python): ids get their names
(cd ThymeKit && swift run thyme-inspect <group>/Journal/journal-YYYY-MM-DD.jsonl <group>/Outbox/Samples <group>/items.json [<group>/Places])
(cd ThymeKit && swift run thyme-inspect mirror <mirror dir> [kid])   # kids, heartbeats, each phone's build; a kid's policy
(cd ThymeKit && swift run thyme-inspect items <group>/items.json [text])
(cd ThymeKit && swift run thyme-inspect journal <group>/Journal/journal-YYYY-MM-DD.jsonl [text])
(cd ThymeKit && swift run thyme-inspect show <any .json> [<items.json> | <mirror dir>])
# A limit question: each limit worked out by EnforcementPlanner itself (its items, budget, grants, use by Apple's totals
# and by samples, exhausted, what passes it and why, when it was reached); --day for an earlier day's samples
(cd ThymeKit && swift run thyme-inspect limits <group> [limit name] [--day YYYY-MM-DD])
# One line per sample, with running totals; samples sharing a start (refetches) marked
(cd ThymeKit && swift run thyme-inspect samples <group>/Outbox/Samples/samples-YYYY-MM-DD.jsonl [item text or id prefix])
# For a question thyme-inspect can't answer, add a subcommand (ThymeKit/Sources/thyme-inspect) rather than a package
# in a temp folder: that rebuilds ThymeCore cold (about 5 minutes).

# One screen in the Simulator, without tapping by hand: the taps from launch, "/"-separated (about 1½ minutes; the
# first run on a Simulator adds the tour's setup). The 4th argument adds launch arguments: sample data the replayed day
# lacks, for the test kid (SampleData): -addTestGrants (requests and every kind of answer), -addTestCategories (Apple's
# category items), -addTestPolicyChanges (Change history, one changing only a ruleset), -addTestProhibited (a Default
# policy prohibiting Games, with -addTestCategories), -addTestOverride (two favorite policies, one applied for 2 hours),
# -addTestGoals (a goal on the first limit, two weeks judged),
# together if need be; -addTestRebuild (no kid name: the Syncing notice of a re-fetch under way, this launch only);
# -addTestPlaces (no kid name: Home and School as the family's places; the screen tour always adds it)
Tools/ScreenMap/shot.sh "Kids/Leo/Day timeline" [out.jpg] [simulator] ["-addTestGrants Leo"]

# Session worktrees that are merged, clean and unused for 2 days (each holds ~1 GB of build): dry run, then --delete
Tools/prune-worktrees.sh [--delete]

# The screen map: screenshots from a Simulator (test data only), the page, then GitHub Pages.
# A change to the app's navigation changes Tools/ScreenMap/build.py's graph too.
Tools/ScreenMap/capture.sh "iPhone 18 Pro" /tmp/screen-map && python3 Tools/ScreenMap/build.py /tmp/screen-map
Tools/ScreenMap/publish.sh /tmp/screen-map

# On a parent phone (unlocked): save one test rule of each kind for a kid, set to fire soon (stable ids);
# -removeTestRules <kid name> deletes them
xcrun devicectl device process launch --device <udid> --terminate-existing com.danfoygel.screenthyme -- -addTestRules <kid name>
# On a parent phone: apply a whole category plan (names, own categories, moves, hidden; CategoryPlan, PLAN.md §15.14)
# for every kid, then the app deletes the file. Plans list the kids' apps and sites: keep them out of the repo
xcrun devicectl device copy to --device <udid> --domain-type appDataContainer \
  --domain-identifier com.danfoygel.screenthyme --source plan.json --destination Documents/category-plan.json
xcrun devicectl device process launch --device <udid> --terminate-existing com.danfoygel.screenthyme -- -applyCategoryPlan
# Parent phones write notification settings and installed subscriptions to
# Library/Application Support/push-diagnostics.txt (copy with --domain-type appDataContainer)
# Every phone writes each family fetch's timing (pages, records, CloudKit vs keeping, main-thread stalls) to
# Library/Application Support/sync-diagnostics.txt: Tools/phones.sh pull <phone> app
```

## Working with Dan

- **Ask before a trade-off he'd notice.** When a design choice changes what Dan gets (it works only while the app is
  open, a local notification instead of a push, a cap on apps, phone-wide instead of per-app), say so and ask before
  building it.
- **Check before claiming.** Before explaining what a phone does, or saying a feature exists or is missing, look:
  pull the phone's data, `devicectl device info apps` for what's installed, grep the code. Say which phone's data
  it was. Mark anything unchecked as a guess.
- **Name where a control is:** "ScreenThyme › Settings › Kids › …" or "iOS Settings › Screen Time › …", never
  just "Settings". When a feature is done, say where it is in the app.
- **Finish the job.** When a change works and its tests pass, ship it as `/bugflow:shipit` does (merge the latest main,
  test, commit, PR) unless Dan said otherwise or only asked a question. No phone install: bugflow's app updates
  install main on the phones once the PR is merged.
- **Phones need Dan's hands.** Before an on-device test, ask once for everything: which phones unlocked, Auto-Lock on
  Never, on the Mac's Wi-Fi or plugged in. Error 4016 or "unavailable" means asleep or off Wi-Fi. Waiting for
  something to happen on a phone, poll it yourself (Monitor, an until-loop of `phones.sh pull` and `thyme-inspect`)
  instead of asking Dan to say "check again".
- **Look at UI with `shot.sh` or a ScreenTour subset** (Tools/ScreenMap/README.md), not by tapping the Simulator by hand.
- **A real phone through iPhone Mirroring** (the Mac app): computer-use taps work in the background, but its scroll
  and drags don't (it sends plain mouse-wheel lines, which iPhone Mirroring ignores; a drag reads as a tap). To scroll,
  run `Tools/MirrorSwipe/mirror-swipe <dy> [x y]` (dy in points, negative scrolls down; x, y from the window's
  top-left, default its middle). It brings iPhone Mirroring to the front, sends a two-finger trackpad drag (phases,
  pixel deltas, trackpad fields, ≤ 140 pt/s, after mirroir-mcp), and puts the front app back. It runs
  `~/Applications/MirrorSwipe.app`, which has its own Accessibility grant: Claude Code's shell has none, so events it
  posts are dropped. `Tools/MirrorSwipe/build.sh` builds and installs the app, signed with the Mac's Apple Development
  certificate so the grant survives rebuilds. A locked Mac ends mirroring, and so does using the phone ("Try Again"
  reconnects).

## Pull requests

- **Never push more work to a merged PR's branch: a merged PR can't be updated.** Check first
  (`gh pr view <n> --json state`); once it's merged, branch from the latest `main` and open a new PR.
- Claude reviews each PR when it's opened (`.github/workflows/claude-review.yml`, which calls
  [bugflow](https://github.com/danfoygel/bugflow)'s review): inline comments and a "🤖 Review (Claude)" summary. It reviews again two minutes after the last push (or on a `/review` comment), so
  push the fixes for a review together; there's no need to ask for another.
- Each review sets the "Claude review" status on the PR's head commit: success only for "looks good to merge". main's
  ruleset requires it, so auto-merge (`gh pr merge --auto --merge`, only when Dan asks) waits for a clean review.
- The bug fixer's PRs carry the `fixer` label. After each review the workflow rates their risk (`risk-high` for
  anything that touches security, stored or synced data, or privacy, by path or Claude's reading; else `risk-low`)
  and merges a low-risk one whose review looks good. The `hold` label stops that. Other PRs never merge by themselves.
- bugflow's triage, fixer and review read `.github/bugflow.json` (the fixer's verify commands, the high-risk paths
  and names) and `.github/bugflow.md` (notes for each prompt) from main. A change to the app's build, tests or
  hazards changes them too.
- The git hooks (`core.hooksPath` is `Tools/githooks`) refuse family names, UDIDs and conflict markers in commits,
  and family names and UDIDs in branch names. Fix the text; don't `--no-verify` past them.
- Parallel sessions collide on counters. Bump `FamilyData.Snapshot.currentVersion` only after merging the latest
  main, to main's value + 1. Don't number new PLAN.md subsections (`### Title`, not `### 15.16`).

## What runs where

- **Simulator:** parent UI, test mode, replay tool with "This phone only". No DeviceActivity fires and no iCloud account, so no capture or sync.
  **Shut down the Simulators you booted when you're done** (`xcrun simctl shutdown <udid>`; `xcrun simctl
  list devices booted` shows them): each runs a few hundred processes, and a dozen left booted by past sessions
  hit the Mac's per-user process limit, after which no shell could start.
- **Real device:** everything else. The first device build with `-allowProvisioningUpdates` registers the App IDs, App Group and iCloud container on the team. CloudKit containers can't be deleted.
- **Device logs:** `sudo log collect --device-udid <udid> --last 30m --output ~/Dev/screenthyme/x.logarchive` (needs
  the user's password). `*.logarchive` is git-ignored; it holds private data, so delete it after use.

## Gotchas

- **Never register many events.** Thousands crashed Apple's `UsageTrackingAgent` on smaller phones (PLAN.md §12).
  The wake alarm is one activity with 20 total-use events (`Shared/ScreenTime/Roller.swift`, `RollingLadder`),
  re-registered by the extension when half are used and at midnight. A fresh registration adds about 9 probes below
  today's total, because iOS can restart its count lower after a grant (PLAN.md §16). Per-app thresholds were removed once data access
  worked (PLAN.md §13; history before `a860884`).
- **Data access** (`AuthorizationStatus.approvedWithDataAccess`, iOS 26.4) needs the
  `com.apple.developer.family-controls.app-and-website-usage` entitlement on the app *and* the monitor extension.
  `DeviceActivityData.activitySegments` is declared in the SwiftUI overlay, so import SwiftUI.
  `FamilyActivityData` can stop answering, for every caller, for 20+ minutes (`visitedWebDomains` most often, which
  takes ~10 s even when well; apps too): never wait on it without a timeout, and never in launch (`InventoryRefresh`).
- `AuthorizationCenter.shared.authorizationStatus` is unreliable in the extension: don't gate on it there.
- Any new authorization grant stops all monitoring; `requestAuthorization` re-registers. It can also restart iOS's
  count of today's use lower: `LadderCalibration` finds the offset, and journaled fires are in our minutes.
- Apple's Screen Time settings for the kid (even re-sent unchanged from a parent's device) can reset ScreenThyme to
  "not determined": extension fetches fail `unauthorized`, and the extension alerts parents (PLAN.md §16).
- **Apple's family Always Allowed list outlives App & Website Activity.** It stays installed on the kid's phone after
  our data-access grant turns Apple's activity off, nothing in Settings shows it, and its apps pass every shield,
  ours included. Empty it (and delete Apple's App Limits and Downtime) before granting data access (PLAN.md §16).
  In device logs, `dmd` gives each app's verdict: "has policy OK", "Shielded" or "is unblockable".
- Silent pushes are rationed: don't depend on one reaching the kid app. Rules reach the extension through the
  `RuleSet.<kid id>` and `Policy.<kid id>` records, fetched at every wake (`KidSync`, App Group `rules.json` and `policy.json`); parents must publish it after every rule change.
- The wake alarm's state is `Rolling/activity.json`. Without it the alarm runs but never rolls or restarts at midnight:
  no fires for the rest of the day. The app re-registers when it's missing, and the extension rebuilds it from the
  epoch; the app holds a background task while registering, since a suspension mid-registration lost it once.
  The midnight restart (`Roller.startDayIfNeeded`) runs at any extension callback of a new day, and the app
  re-registers when the state is from an earlier day. The journal notes each restart ("wake alarm: new day").
- Several sessions install builds on the kid's phone. A build from a branch behind `main` silently undoes `main`'s
  work there (it once dropped `tm`): install only with `Tools/phones.sh`, which refuses such a branch. Which build a
  phone runs: `thyme-inspect mirror` (each phone's commit).
- **`DeviceActivityCenter.stopMonitoring([])` stops every activity.** Only `Roller.registerAll` does that, on purpose.
- Every registration replays today's already-passed thresholds (counted from midnight), in random order, sometimes ~2/s.
  A first registration late in the day becomes a chain of rolls for a few minutes, each journalled as an
  `intervalEnd`/`intervalStart` pair. The reconstruction treats the replays as one burst; avoid needless
  re-registration (`ensureMonitoring` is throttled).
- iOS also repeats already-passed thresholds with no registration at all, every second or two (PLAN.md §16, "iOS
  repeating minutes already passed"). The extension doesn't journal a fire at or below today's total
  (`FireVerdict`) and does a repeat's wake work at most once a minute; `monitor-state.json` counts them.
- After a kid's phone grants `.child` authorization, restart it, or no Screen Time data reaches apps.
- **Shields need tokens; Apple's usage data has only bundle IDs.** Enforcement uses scanned items
  (`TrackedItem.isScanned`, PLAN.md §15.3). The kid app makes and matches them from Apple's lists at launch and in
  the background (`InventoryRefresh`, `FamilyInventory`: `FamilyActivityData` gives each app, website and category
  its name and the picker's own token; `TokenMatching` matches them); the app scan (`AppScan`) is the way back. A shield list with more than 50 tokens shields nothing, and
  50 apps (and 50 websites) one by one is the cap for all stores together: overflow stores don't add room
  (`ShieldBudget`).
- Matching by screenshot and by a parent's camera (QR codes from filtered reports) and the minute-of-use matcher
  (`tm`) are retired: Apple's lists match every app (PLAN.md §15.6). Launch stops `tm` and deletes their App Group
  files (`RetiredTokenMatcher`). `Heartbeat.lastTokenPairing` keeps its name: it's the last apps-list import.
- **A website shielded by its token shields its own app**, with iOS's grey "Restricted" page (our shield extension
  isn't asked). A pass for an app lets its websites through with it (`AppWebsites`, PLAN.md §15.3). In device logs,
  dmd's verdict for each app lists the associated sites it went by.
- A press on a category shield (Downtime) names only the category, so the kid picks the app in ScreenThyme's
  `AskForTimeView` (PLAN.md §15.4).
- **Parent controls on a kid's phone** (scan, choose ScreenThyme, start monitoring, one more
  minute's length, Debug) are locked once it has the family's link key; a parent's phone nearby unlocks them for 15
  minutes (Settings › Kids › the kid), and they lock when the app leaves the foreground (`ParentUnlock`, PLAN.md
  §4.9). A new kid-side setup or debugging control belongs behind `parentControlsOpen`.
- **Schedules** (PLAN.md "Schedule and modes"): a kid's modes (Swimming, Skiing) live in `Policy.schedule`, each with
  times and an optional geofence around a family place; the top one scheduled where the phone is (`Schedule.now`,
  `KnownLocation.latest` from place events) is in effect, else Default (on screen, modes are scheduled policies). Each
  can use a family policy (`ScheduleMode.policy`), and so can Default (`Schedule.defaultPolicy`). The one in
  effect is enforced: its utilization with breaks (`BreakTracker`, PLAN.md "Utilization"), its prohibited categories
  with the `prohibited` store (`EnforcementPlan.prohibited`, PLAN.md "Family policies"); a `mode.next` alarm
  reconciles at the schedule's next change. `Policy.breaks` is retired: kept for old saves' history, never enforced.
  Rulesets are gone: a
  policy saved with them loads with the rules of the one in effect on most days.
- **The family's places come from Wife360** (PLAN.md §19, "Places from Wife360"): the app (never an extension) reads
  the `Place` records of the family's Wife360 zone (`group-<uuid>`) from `iCloud.com.danfoygel.wife360`, which only the
  app's App ID has (ticked by hand in the developer portal). ScreenThyme never writes places; parents add and change
  them in Wife360. Wife360's `Place` JSON (`id` "place-<uuid>", `name`, `coordinate`, `radius`) is decoded here
  (`Wife360Place`): a change there changes this. Kids' phones fence the nearest 19 and those the schedule uses
  (`FencePlan`).
- Token `Label`s don't render inside menus (menu-style `Picker`); use lists.
- Quick simulator taps don't flip SwiftUI `Toggle`s; use a ~0.2 s press.
- `DeviceActivityEvent` with no tokens means all activity (the wake alarm).
- The Enforcer's activities are `dt.<id8>`, `lim.<id8>`, `om.end`, `brk.end` and `mode.next` (`Enforcer.owns`); everything else is the wake alarm's
  (or the retired `tm`, stopped at launch).
- Event names are `t.<minute>` (in iOS's count; journaled in ours) and probes `p.<minute>` (never journaled); the activity is `st.<epoch8>.tot`. Old journals also hold per-app `i.<itemUUID>.<minute>`
  fires, which are ignored.
- The nearby link (PLAN.md §17) runs while the app is open, over Wi-Fi (Bonjour) and Bluetooth (L2CAP) at once:
  kid phones listen, parent phones dial. A kid phone's Bluetooth side also runs in the background: a parent's phone
  dialing wakes (or relaunches) the kid app, which sends what the parent hasn't confirmed having and a `bye`; the
  parent's answering `bye` ends the wake (20 s at most). It needs the family's `LinkKey`
  record, fetched once with the internet. Records sent nearby keep their CloudKit ids. Its events go to Application
  Support/nearby-diagnostics.txt, kept across launches.
- **Bug reports go to a private GitHub repo, never this public one** (PLAN.md §18). Each phone files its own with the
  token in the family zone's `IssueTracker` record (Settings › Bug reports on a parent's phone), through the BugFiler
  package (`AppModel+BugReports`); screenshots are attached with GitHub's user-attachments upload. A new screen gets
  `.walkthrough(Walkthroughs.…, help:)` then `.bugButton()` beside its `navigationTitle` (`import BugFilerUI`).
- **Every screen has a tour** (the "i" beside the bug, as in Wife360; `ScreenThyme/Help/Walkthrough.swift`): its steps
  are in `Walkthroughs.swift`, each pointing at a view the screen marks (`.walkthroughTarget`, `WalkthroughRows`,
  `WalkthroughSection`) or a title bar button by its label (`Step.bar("Menu")`). Its More help opens the screen's
  written help (a `ScreenHelp` static in `ScreenThyme/Help/`). A change to a screen's controls changes both. Never mark
  a `Section`, `ForEach` or `Group` (the list draws it as one cell), nor wrap rows with `.swipeActions`, `.onDelete` or
  `.onMove` in `WalkthroughRows`: mark those rows' labels with `.walkthroughArea`. To see a tour's spotlights:
  ScreenTour's `testWalkthrough` (Tools/ScreenMap/README.md).
- **BugFiler** is a private package (github.com/danfoygel/bugfiler, its own repository at `~/Dev/bugfiler`), at one
  range (up to the next major from `1.0.0`: `majorVersion: 1.0.0` in `project.yml`,
  `.upToNextMajor(from: "1.0.0")` in `ThymeBugs/Package.swift`): change both together. SwiftPM fetches it with this
  Mac's git credentials. A change to BugFiler is released there as a tagged version; a 1.x release reaches the app
  with no change here (each new worktree resolves the newest 1.x, as no `Package.resolved` is committed). Only a new
  major version, which can break the app, needs both raised.
- A parent's mirror (`FamilyData`) carries a snapshot version: bump it when stored types change. Phones then decode
  again the records they kept as fetched (`RawRecordLog`); when that log isn't whole, they fetch again by name only the
  records outside day files, keeping the change token (`MirrorRebuild`). A change to how fires, samples, pickups or
  place events are stored bumps `Snapshot.currentDayFilesVersion` too: the day files are then fetched from scratch. A
  bump that decodes records older builds dropped (a new record type) raises `Snapshot.rebuildByNameSince` to its own
  version: those records may be in neither the old snapshot nor a partial log, so the zone is fetched from scratch.
- Files and records hold times in whole milliseconds (`JSONEncoder.thyme`). Stamp a time that's kept in memory and
  compared with its saved copies with `Date.wholeMilliseconds`, and compare policy saves' times with `isLaterSave`:
  copies saved by older builds can be 1–2 ms behind.
- **Every upload from a kid's phone carries its `Heartbeat`** (PLAN.md §4.7), the extension's too, which copies what only
  the app can read from the app's last (`heartbeat.json`, `KidHeartbeat`, `Heartbeat.copyAppFields`): a new field goes
  in `KidHeartbeat.readable` if both can read it, else in `AppModel.makeHeartbeat` and `copyAppFields`. Parents read when
  a phone was last heard from, its battery and its receipt from it alone, never from another record. Never answer a push
  with a save every time: it wakes the other kids' phones, whose saves wake this one (`HeartbeatFile.interval`).
- Record names are `<Type>.<uuid>`, saved with `.allKeys`, so every upload is idempotent. Except `Policy`: parents'
  saves merge onto the server's copy and use `.ifServerRecordUnchanged` (`PolicySaves`, `Policy.merging`), so two
  parents saving one kid close together keep both edits.
