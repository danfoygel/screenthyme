# ScreenThyme — Plan

Near-real-time, per-app screen time for our kids' iPhones, viewed on the parents' iPhones, and Screen Time limits
that ScreenThyme enforces itself. This file describes the design as built, the platform facts it rests on, and what's
still to build (§6). Section numbers are referenced from the code; keep them stable.

## 1. Problem

Apple's built-in Screen Time has two problems for us:

1. **Precision.** It shows totals per app and per hour, but not *which app was used, when, and for how long*.
2. **Latency.** Kid usage sometimes takes hours or days to reach the parents' phones, because of iCloud Screen Time sync.

An app that reads the usage data can't share the phone with Apple's Screen Time (§15), so ScreenThyme also replaces
Apple's limits.

## 2. Goals and non-goals

**Goals**
- **Every app and website** tracked individually with exact per-app minutes (Apple's own numbers, §13), and nothing
  to hand-pick.
- A **timeline** showing when each app was used, placed to within about a minute of use (§4.2).
- On both parents' phones, about **1 minute** after use to see that the phone is in use and what's being used.
- Push **alerts** for quiet-hours use, daily thresholds, long sessions, new apps, requests for more time, and
  **health**: the kid phone stopped reporting, lost authorization or data access, stopped monitoring, or had a
  setting turned off.
- **Enforcement**: Downtime, app limits, Always Allowed, Blocked and Content & Privacy restrictions, with requests for
  more time answered from a parent's phone (§15).
- History kept **forever**.
- 2 parents and 1–2 kids, all on **iOS 26.4+**.

**Non-goals**
- Mac, iPad or web viewers. (A kid's Mac as a captured device is a spike, §20.)
- App Store distribution. This is a family-only app installed with development builds from a paid developer account.
- Content inspection: no screenshots, messages or browsing contents.
- Communication Limits (no API).

## 3. Platform reality (Nov 2026; iOS 27 is current)

| Fact | Consequence |
|---|---|
| **Data access** (iOS 26.4: `approvedWithDataAccess`, `DeviceActivityData.activityData(...)`) gives exact per-app and per-website seconds by **bundle ID and domain**, hourly at finest, fresh to the second. Officially EU-only for customer installs, but it works with development builds on our US accounts, under `.child` too (§13). | This is the capture. Apple's data has no display names and no tokens. |
| Only one app or service holds a phone's usage data. Granting ScreenThyme data access turns Apple's App & Website Activity off; configuring Screen Time for the kid in Settings takes it back (§15, §16). | ScreenThyme replaces Apple's limits; parents must not set Screen Time for the kid in Settings. |
| The **DeviceActivityReport** extension is sandboxed: no network, no App Group writes, no export. It can read the App Group. | Used for on-phone display only: Apple's own numbers. |
| The **DeviceActivityMonitor** extension gets threshold and interval callbacks, can write the App Group, make network requests if it blocks briefly, and has a ~6 MB memory limit and a few seconds per callback. | Our wake-up and capture loop (§4.1). It stays small: JSON files, no SwiftData. |
| At most **20 monitored activities** per app. **Thousands of registered events crash Apple's `UsageTrackingAgent`** on smaller phones (§12). | One wake-alarm activity with 20 events; the rest of the budget is enforcement's. |
| Every registration **replays today's already-passed thresholds**, counted from midnight, in random order, sometimes ~2/s, for up to ~8 minutes. A new authorization grant can restart iOS's count of today's use lower (§16). | The reconstruction treats replays as one burst; the wake alarm calibrates against iOS's count. |
| Threshold delivery is unreliable on iOS 26+ (early, immediate or missed fires). | Fires are only wake-ups and "in use" hints; the minutes come from Apple's data. |
| **Shields need tokens** (`ApplicationToken`, `WebDomainToken`, `ActivityCategoryToken`); tokens are opaque, can't be decoded, and Apple's usage data never includes them. A shield list with more than 50 tokens shields nothing, and 50 apps (and 50 websites) one by one is the cap for all of an app's stores together. | Apple's lists (or an app scan) give tokens, matched to bundle IDs (§15.3, §15.6); `ShieldBudget` keeps within 50. |
| `Label(token)` renders a kid's tokens as names and icons on a parent's phone in the same family (in lists; menu-style `Picker`s draw them blank). | Scanned items show by `Label` until matched. |
| Categories are **Apple's fixed list** (Social, Games, Entertainment, …); each app is in one. | Category limits and totals use them as-is; groups (§15.8) are the parents' own. |
| **`.child` authorization** needs a parent's approval on the kid's phone; the kid then can't delete the app. No callback when it's revoked. After granting it, the phone needs a restart before any Screen Time data reaches apps. | Heartbeats detect tampering (§4.7). |
| `AuthorizationCenter.shared.authorizationStatus` is unreliable in the extension. | The extension never gates on it; a refused fetch says data access is gone. |
| Family Controls **distribution** entitlement is needed for TestFlight and the App Store. | We ship Xcode development builds. |

## 4. Design

### 4.1 Capture (kid's phone)

**The wake alarm.** One `DeviceActivity` activity, `st.<epoch8>.tot`, on a repeating daily schedule, with 20 rolling
total-use thresholds (`includesAllActivity`), one per minute of use: `t.<minute>` (`RollingLadder`,
`Shared/ScreenTime/Roller.swift`). It wakes the monitor extension each minute the phone is in use. The extension
re-registers the next 20 once half are used, and starts over at the first callback of a new day
(`Roller.startDayIfNeeded`; the journal notes "wake alarm: new day"). A fresh registration also adds probes below
today's total to find iOS's count (§16). The alarm's state is App Group `Rolling/activity.json`; the app re-registers
when it's missing or from an earlier day, and the extension rebuilds it from the epoch. Each registration is recorded
as a `LadderEpoch`.

**Each wake** (`ThymeMonitorExtension`):
1. Appends the fire to the day's **journal** (`Journal/journal-<day>.jsonl`, append-only, `flock` + `fsync`), in our
   minutes.
2. Fetches today's per-app data (`Sampler`, ≤ 3 s) and writes the change since the last fetch as `UsageSample`s, plus
   any app or website seen for the first time as a `TrackedItem`. Today's pickups and notifications go in the day's
   `PickupReport` when they changed (§13).
3. Evaluates the alert rules (`RuleEngine`, §4.6) and the data-access check (§16).
4. Rolls the alarm if needed, and reconciles enforcement (`Enforcer.reconcile`, §15.2).
5. Uploads to CloudKit and fetches the kid's rules, policy, answers and family places by name (`Uploader.flush`,
   `KidSync`), waiting at most 3 s. Anything left waits in the outbox for the next wake or the app. Samples are kept
   a file per day (`Outbox/Samples/`, `SampleStore`), each with its ledger of uploaded ids, so an upload reads only days
   with samples still to go; the other outboxes drop records uploaded more than 31 days ago, with their ledger lines
   (`OutboxCompaction`), so no wake reads the install's whole history. A failed upload,
   or one still going when the wait ends, is noted in the journal with its step, record count and error
   (`UploadHealth`, App Group `upload-health.json`, shared with the app's uploads): each kind (process, step and
   error kind) once, again every 15 minutes while it lasts, and once when uploads work again.
6. Meters its own energy use (§4.10).

The app does the same sampling and upload on launch, background refresh and silent pushes, and registers the alarm
(off the main thread, under a background task; `ensureMonitoring` is throttled to avoid replays). A new authorization
grant stops every activity, so the app re-registers after any authorization request.

### 4.2 Reconstruction (pure Swift, `ThymeKit/Reconstruction`)

**Inputs** for one kid and day: the wake alarm's fires (when the phone was in use), Apple's samples (what was used,
exactly), and tracking starts (minute-0 fires uploaded at each registration).

- **In-use minutes:** each total fire ends one in-use minute. A registration's replay burst is counted as
  "before tracking", not placed. Duplicates and fires faster than wall-clock time are dropped as suspect.
- **Phone in use** (`DayTimeline.clockMinutes`) is in clock minutes: each run of use counts its minutes but never more
  than it lasted, plus the minutes before tracking. iOS's all-activity count can run faster than the clock: an app
  showing an ad in a web view counted 1.4–2 minutes for each one that passed, so the ladder's top minute was far above
  both the time that passed and the apps' total. The phone-wide daily alert counts the same way
  (`MonitorDayState.inUseMinutes`).
- **The Timeline's Phone in use row** (`InUseStrip`) doesn't come from the fires: it's the sum of the app bars drawn
  below it, so the two always agree. iOS can fall many minutes behind on the fires during steady use in one app, then
  deliver them at once, which left the row empty above an app's unbroken bar.
- **Totals** are Apple's: a day's samples for an item add up to its exact total.
- **Placing use in time** (`CheckIns`): the day is split at its check-ins (wakes and fetches). An on-time wake places
  the use it reports on the minutes just before it, shared among the apps reported there. Use in a stretch with no
  wake although Apple counted 2+ minutes ("blind"), or ending in a burst, is drawn at a best guess and marked
  "somewhere in" its window. A coverage line shows how well each stretch is placed.
- **Blocks and runs:** an item's back-to-back pieces merge into one block; gaps of more than 2 minutes end a run.
  Use under 2 minutes is hidden by default.
- **Websites inside apps** (`WebMirror`): Apple reports a website's time under its App Store app's bundle ID too, even
  when the app isn't installed, and under an in-app browser's host app. An app with use that was seen before the last
  import of Apple's apps list and that no import matched isn't installed (the list has every installed app), so its
  time is its website's; apps seen since, or before any import, count as websites when their time falls inside
  Safari's (95% of the week) or another app's. Both are left out of all-apps totals and limits. A browser's or Home Screen web app's block is
  named after the website whose time matches its own (Apple counts a browser's use under the site's domain too), and
  lists of use (a kid's day, by place, the kid's own apps) give that time to the site, not the browser (`BrowserSites`).
  Apple also counts a web view inside any other app under its site: ads (googleads.g.doubleclick.net,
  imasdk.googleapis.com) and in-app browsers, beside the app's own time, which already holds it. A banner ad gets as
  much time as the game it sits in. A site's time that no browser in its fetch can account for is the app's: lists,
  blocks and places leave it out. iOS's own sheets over an app (the Face ID prompt, the screenshot editor, Wallet's pay
  sheet: `BuiltInApps.isOverlay`) are counted on top of the app beneath too, so they get no blocks and lists leave them
  out. Limits and shields still go by Apple's numbers.
- **The call screen** (`ItemAliases`): Apple's data has iOS's call screen (`com.apple.InCallService`) apart from Phone.
  Phone's own time is dialing, recents and voicemail; the call screen's is a call with the screen on (phone, FaceTime
  and other apps' calls, which Apple doesn't tell apart). Their seconds never matched, so lists and timelines show the
  call screen's use as Phone's, and like Phone it's never blocked and all-apps limits don't count it.
- **Live status** (`LiveStatus`): "in use" when the latest wake is under 2 minutes old; "probably X" is the listed app
  with the most use in the latest fetch. When that fetch is over 2 minutes old (data access can stall) but from
  this run of use, the card says "Probably X", with no "for N min"; from before this run, plain "In use".
- **Categories** (`CategoryUsage`) and **heatmaps** (`UsageHeatmap`, hour by weekday) come from the same samples.

Raw fires and samples are the source of truth; timelines are derived on the parent's phone (and the kid's own, §4.9),
so better heuristics re-render all of history. `thyme-inspect` runs the same reconstruction on files copied off a
phone.

The wake alarm's total runs about 13 minutes a day below Apple's numbers on both phones; Apple's per-app data matches
Apple's Screen Time.

### 4.3 Sync: CloudKit

- **Topology:** the first parent owns a custom zone `Family` in their private database. A zone-wide `CKShare` adds the
  other parent and each kid's Apple Account (read/write). Records are named `<Type>.<uuid>`, carry a JSON payload and
  are saved with `.allKeys`, so every upload is idempotent.
- **Kid phones** write fires, samples, items, epochs, heartbeats, energy reports, alerts, time requests, extra-minute
  uses and place events. **Parents** write kids, rules, rule sets, policies, policy changes, answers (`TimeGrant`),
  pings, family places, app names, app icons, the link key and the issue tracker.
- **Kid phones don't depend on pushes**: the extension fetches `RuleSet.<kid>`, `Policy.<kid>`, `FamilyPlaces`, `AppNames` and the
  answers to open requests by name at every wake (`KidSync`; back-to-back wakes within 45 s skip it). A parent's change
  reaches a phone in use within about a minute.
- **Parents** keep a local mirror (`FamilyData`, Application Support/FamilyData): fires, samples, pickups and place
  events in one JSON-lines file per kid per day (`DayRecordFile`), which a page of a fetch appends its records to
  without reading the file, and everything else in `snapshot.json`, rewritten only when a page brings records it holds
  (each kid's last fire, which every page of fires moves, goes in `last-fires.json` meanwhile, and its heartbeat, which
  comes with every upload, in `heartbeats.json`). Older builds kept a
  day as one JSON array, converted when first read; the change bumped the snapshot version, so an older build installed
  again rebuilds its own files from the raw records. They fetch zone changes on silent pushes (`CKRecordZoneSubscription` for the owner,
  `CKDatabaseSubscription` on the shared database for participants), on launch and background refresh, and every
  30 s while open. Saves that fail for lack of network wait in `PendingSaves` and retry at every refresh. Each fetch
  keeps every page as it arrives and saves the change token after it, so a backlog (a day of every kid's fires and
  samples, after the app wasn't open) survives a background launch cut short or an error on a later page; while one
  brings more than a page, the Kids screen shows a spinner that says "Catching up with iCloud" when tapped (`CatchUpNotice`).
- **Alert pushes:** the owner has a `CKQuerySubscription` on `Alert` with visible `notificationInfo` built from the
  record's title and body, so banners arrive without waking the app. A participant parent posts a local notification
  for alerts under an hour old when a silent push's fetch brings them (`Notifier`). Every launch ensures the role's
  subscriptions and checks each result; `Application Support/push-diagnostics.txt` shows what a phone has.
- The mirror carries a snapshot version: bump it when stored types change. It also keeps every fetched record as
  CloudKit sent it (`RawRecordLog`, FamilyData/raw), so a bump decodes those again on the phone instead of fetching
  the whole zone (over 100,000 records by December 2026, mostly fires and samples: hundreds of pages at ~3 s each, most
  of an hour with the app open). Of a kid's heartbeats it keeps one an hour at most; the mirror has the newest. The log
  is whole only after a full fetch it began, and only while every write since
  reached the disk. When the saved change token isn't the one it noted (iOS ended the app between the two saves, say),
  the phone rebuilds from it anyway and fetches on from its token, which brings again whatever changed after it.
- When the log isn't whole, the phone keeps its change token and fetches again by name only the records outside day
  files (`MirrorRebuild`, `FamilyData.rebuildByName`): the old snapshot's and the log's, a few thousand, 200 per
  request. One the zone no longer has counts as deleted; the fetch then goes on from the token. The day files stay as
  they are, so a change to how fires, samples, pickups or place events are stored bumps
  `Snapshot.currentDayFilesVersion` too, which fetches the zone from scratch. So does a bump that decodes records older
  builds dropped (a new record type): one fetched before the log began is in neither the old snapshot nor the log, so
  such a bump raises `Snapshot.rebuildByNameSince` to its own version. So too a bump with no token saved, or with an
  old snapshot that couldn't be read: once dropped, a token comes back only at the end of the whole zone. Offline or
  busy, the fetch by name waits for the next refresh; any other failure, of a request or one record, fetches from
  scratch rather than stop every refresh at it. A request too large for CloudKit is split in halves. A rebuild by name
  learns of deletions as unknown names, so unlike a fetch from scratch it drops no unseen kids, rules or pings.
- A full re-fetch keeps showing the old snapshot, saves the change token after each page so it resumes, and blocks
  policy and rule saves until it ends. A bump during one fetches on rather than starting over, and decodes the whole
  log again when it ends. Each verdict, and why, goes to sync-diagnostics.txt.

### 4.4 Data model (CloudKit record types, `Model/Records.swift` and `Model/Policy.swift`)

| Record | Key fields |
|---|---|
| `Kid` | `id`, `displayName`, `colorIndex`, `deviceName`, `isTest` |
| `TrackedItem` | `id` (derived from kid, kind and identifier, so every phone agrees), `kind` (app/domain/category), `identifier` (bundle ID, domain, category name, or `token:<hash>` for a scanned item), `name?`, `tokenData?`, `category?`, `nickname?`, `firstSeen`, `match?` (a scanned item's item from Apple's data) |
| `LadderEpoch` | `kidID`, `startedAt`, `activityNames` |
| `UsageFire` | `kidID`, `minute`, `firedAt`, `day`, `epochID` (total fires only; minute 0 marks a tracking start) |
| `UsageSample` | `kidID`, `itemID`, `day`, `start`, `end`, `seconds`, `reportedAt` |
| `Heartbeat` | `kidID`, `at`, `source` (fire/backgroundRefresh/ping/launch/manual/nearby), `authStatus`, `activeActivities`, `expectedActivities`, `appVersion`, `backlogCount`, `lastFireAt`, `batteryLevel`, the Settings switches (§4.7), `lastTokenPairing`, `appAt` (when the app last read what only it can), `receipt` (§15.17); one per kid, overwritten, with every upload |
| `EnergyReport` | `kidID`, `day`, `deviceModel`, `monitor` and `app` usage (energy, CPU time, wake-ups, callbacks, launches); one per kid per day, overwritten about once an hour |
| `PickupReport` | `kidID`, `day`, `updatedAt`, per hour: pickups without an app, first pickup, and each app's pickups and notifications; one per kid per day, overwritten about once an hour (§13) |
| `PolicyReceipt` | carried in the heartbeat; also a record of its own on each change, for parents' phones on older builds: `kidID`, the stored policy's `updatedAt` and when it arrived, the answers applied (request, when); one per kid, overwritten (§15.17) |
| `Alert` | `kidID`, `ruleID?`, `itemID?`, `at`, `title`, `body` |
| `Rule`, `RuleSet` | a rule's `condition` (§4.6) and `enabled`; `RuleSet.<kid>` holds all of a kid's rules |
| `Policy` | one per kid: Downtime, limits, limit warnings, Blocked, Always Allowed, Uncounted, restrictions, groups, temporary changes and the schedule of modes (§15.1, "Schedule and modes") |
| `PolicyChange` | the kid, time, parent's name, the policy before and after, `until?` (§15.7, §15.10) |
| `TimeRequest`, `TimeGrant` | a request for more time or to always allow (item, reason, minutes, note) and its answer (`TimeGrant.<request id>`) |
| `ExtraMinuteUse` | one more minute taken on the kid's phone (§15.5) |
| `LimitGoalDay` | one per limit with a goal per day, once judged on the kid's phone: use, goal, limit, what the goal takes off before and after ("Adaptive goals") |
| `Ping` | a parent's liveness check |
| `LinkKey` | the nearby link's family secret (§17) |
| `IssueTracker` | the bug repository and token (§18) |
| `PlaceEvent`, `FamilyPlaces` | where the kid's phone was, and the family's named places (§19) |
| `AppNames` | one per family: names parents gave apps, websites and categories, by kind and identifier (§4.5, §15.14); old records also hold apps hidden before Hidden was a category (`legacyHidden`) |
| `AppIcon` | one per app or website: the icon parents chose for it, a 128 px JPEG, for every kid (§4.5) |
| `AppSummary` | one per app or website: a sentence or two on what it is, by Apple Intelligence on one parent's phone, for every phone (§4.5) |
| `AppLookChange` | one per parent's change to an app's name or icon: who, when, old → new, Apple's name; parents only (§4.5) |
| `ParentPhone` | one per parent phone (`ParentPhone.<phone id>`): name, model, app version, battery, Low Power Mode, last sync, offline, changes waiting, kids nearby, notifications; saved after a refresh when something shown changes, else every 10 min (§4.8) |

### 4.5 App names

- Items from Apple's data have bundle IDs or domains. Parents' and kids' phones name apps from the App Store's public
  lookup (`itunes.apple.com/lookup?bundleId=`, cached in `app-catalog.json`) or `BuiltInApps`, with icons; websites
  get their site icons. Nicknames override. The cache also keeps each app's listing (`AppStoreListing`: age rating and
  its advisories, price, developer, store link) for its details screen's About section; an entry cached without one,
  or without advisories, is looked up again, as is one whose lookup failed (no network, a status other than 200);
  only an app the store says it lacks waits for another launch. The lookup has no field for ads or in-app purchases.
- **Parents' names** (`AppNames`, one record per family, set on an app's details screen) override Apple's everywhere:
  parents' and kids' screens, alert text and the block page. They're keyed by kind and identifier, so one name covers
  that app for every kid; a scanned item goes by its match's. Phones apply them to items as nicknames when they read
  items to show (`FamilyData.items`, `AppGroup.loadNamedItems`), never to the items they save, which the kid's phone
  owns and rewrites.
- A name or icon could hide what an app is ("Calculator" for a mail app), so each change is kept as an
  `AppLookChange` (who, when, the name before and after, Apple's name) and shown under Alerts › Edits with "All"
  chosen, since it covers every kid. Edits, the change history and the save sheet name a renamed app with Apple's name
  after the parent's: "Calculator (Gmail)".
- Scanned items (tokens, §15.3) render by `Label(token)`. A matched scanned item is named, sorted and searched by its
  match; a matched app takes its token's icon before the store's.
- **Parents' icons** (`AppIcon`, chosen from Photos on an app's details screen, cropped to a centered square and scaled
  to 128 px) come before every other icon on parents' and kids' screens, a token's `Label` included (its name stays).
  One record per app or website, id from its kind and identifier, so one icon covers it for every kid; a scanned item
  shows its match's. "Use Apple's icon" saves the record with no image instead of deleting it. Phones get them with
  the zone's changes (`FamilyData`, which hands them to `AppCatalog`); the block page and the extensions don't show them.
- **Summaries** (`AppSummary`, ThymeCore's `AppSummaries`): a sentence or two on what each app or website is, first
  under About on its details screen, on parents' and kids' phones. Apple Intelligence's on-phone model
  (FoundationModels, permissive guardrails for summarizing given text) writes it on a parent's phone from the App
  Store lookup's description, category and developer, or the site's home page (title, `og:site_name`, meta
  description and visible text, read in one pass over the bytes; the domain's parent domain when the domain has no
  page). It's written once for the family: one record per app or website, id from its kind and identifier, saved
  through `PendingSaves`, and every phone gets it with the zone's changes. One parent phone writes the backlog: each
  says in its `ParentPhone` whether Apple Intelligence is on (`writesSummaries`), and among those heard from in the
  last day the smallest id writes (`AppSummaries.isWriter`), newest first, one at a time while ScreenThyme is open.
  Any parent's phone with Apple Intelligence also writes the one whose details it opens, when none exists. A record
  without text (not in the App Store, a bot-check or error page, a host with no page, the model declining) means no
  phone tries again; a page timing out (20 s for the whole fetch; at most 600 KB is read) or dropping the connection,
  or the model failing on one, waits for the next launch; being offline or the model unavailable stops the backlog until its next pass (each
  minute), putting nothing off.

### 4.6 Alerts

Rules are edited on a parent's phone, published as `RuleSet.<kid>`, and evaluated **on the kid's phone** at each
wake (`RuleEngine`), so an alert doesn't depend on the parent's phone waking up.

| Rule | How it works |
|---|---|
| **Quiet hours** | A wake inside the window → "phone in use" at once, then "still on the phone" every `repeatEvery` minutes, naming the app. |
| **Daily threshold** (whole phone or one app) | Checked at each wake against today's total (in clock minutes, as "Phone in use" counts it) or Apple's per-app seconds: fires within a minute of use of the limit. |
| **Long session** | The current run of use (from wakes) passes N minutes → alert naming the app with the most seconds in it. |
| **New app** | An app or website never seen on this phone before. |
| **Staleness** | Evaluated on parents' phones (§4.7), with the rule's hours and waking hours. |

The kid's phone also alerts on its own when data access is lost (§16) and for every request for more time (§15.4).
Alerts upload at the same wake and reach the owner's banner within about a minute. Development builds can seed one
test rule of each kind with the `-addTestRules <kid name>` launch argument (CLAUDE.md).

### 4.7 Health and tamper detection

- **A heartbeat goes with every upload**, in the same request, from the monitor extension or the app (`Uploader`), and is
  the only record parents' phones go by for when a phone was last heard from, its battery, its version and what arrived
  on it (`receipt`, §15.17). It also goes over the nearby link, and with nothing else to upload at app launches,
  background refresh (`BGAppRefreshTask`) and **pings**: a parent's `Ping` reaches the kid app by silent push, and it
  answers with a heartbeat ("Ping now" under a kid's Health).
- **An upload with nothing to send** (a push woke the app, say) sends one only when the last is 15 minutes old
  (`HeartbeatFile`): each save pushes to the family's other phones, so two kids' phones that answered every push would
  wake each other without end.
- **The extension can't read everything** (`KidHeartbeat.fromExtension`): Screen Time access, the Settings switches, the last
  unlock and Wife360's last fetch are copied from the app's own last heartbeat (`heartbeat.json`), whose time goes along
  (`appAt`, "ScreenThyme last ran" under Health). Background App Refresh read as off in Low Power Mode isn't copied:
  that mode may have ended.
- **Older builds** sent heartbeats only from the app, between uploads without one. Parents' phones tell by a missing
  `appAt`, and then also count the last use and the energy report as heard from (`HealthEvaluator.lastHeard`), and the
  energy report's battery (`BatteryReading.latest`).
- **Each heartbeat reports** authorization status, registered and expected activities, the upload backlog, app version,
  last fire, battery, the last import of Apple's apps list, and the Settings switches the kid can turn off and no app can lock:
  Background App Refresh, cellular data, Local Network (as the nearby link last found it: no API says), Bluetooth,
  iCloud (signed in, on for ScreenThyme), Location (Always and precise, only while places are watched, §19) and Low
  Power Mode (`DevicePermission`, read by `DevicePermissions`). Debug → Permissions lists every permission with this
  phone's answers, and on a parent's phone what each kid's phone last reported.
- **Parents' phones check** (`HealthEvaluator`) and alert at once for: authorization not approved, approved without
  data access, missing activities, no word for more than the staleness rule's hours during waking hours (default 3 h,
  7:00–22:00; notified only once a second check 2 minutes later still shows it, since one fetch can be behind
  CloudKit, `IssueHold`), and a switch turned off. Warnings: a backlog of 50+, Low Power Mode (which also reports Background App
  Refresh as off, so that alert waits until it's off).
- `.child` authorization keeps the app installed; turning off Background App Refresh or connectivity only delays
  delivery, because data is queued locally.

### 4.8 Parent UI (Kids, and a menu: Alerts, Places, Settings)

The app opens on Kids, which has no tab bar. Its gear opens the menu (`ParentMenuView`), where Alerts, Places and
Settings are tabs along the bottom, opening where it was last; the first tab, Kids, closes it. A bell with a count shows
beside the gear only while Alerts has something new. Wife360's map and menu work the same way.

- **Kids:** a card per kid, two to a screen, with what a parent needs from day to day ("The Kids screen" below).
- **A kid's page:** one day on one screen ("A kid's page" below), and below it the totals, the night's rest, the
  schedule, a usage heatmap, Where (§19), and links: the day as a calendar with concurrent apps side by side and the
  day's events marked at their moment (`DayEvents`: limits used up, which the kid's phone notes as `LimitReached`
  records when its plan newly shields one; one more minute; requests for more time, their answers and early ends;
  alerts); Time by category; pickups and notifications (by app and by hour); the change history.
- **An app's details** (§15.9).
- **Alerts:** every alert, with requests for more time answered in place.
- **Places:** §19.
- **Settings:** a row per kid (their rules, a health check or warning with when the phone was
  last seen and its battery, `HealthBadge`), opening the kid's settings (Screen Time policy, Health with permissions,
  energy and battery, Ping now, Apps seen, Raw usage, Raw location, token matches, Rules); a row per parent phone
  (`ParentPhone`: sync, changes waiting, battery, notifications), this phone's first as **You**, opening its own
  settings (name, nearby, notifications, Permissions, push subscriptions, test mode), the other's a read-only view;
  then the family (invite, Bug reports, CloudKit records: the zone's records by kid, type and age), and Phones: each
  family phone's build (`PhoneBuild`, `BuildCheck`), marking those behind the newest.

#### The Kids screen

`ParentHomeView`: two cards fill an iPhone's screen, and more scroll. Each is at least half its height, shows the most
rows that fit there (`CardRows`: up to six apps and any number of limits, with "+N more" for the rest), and grows only
when three of each, or larger text, need more. A kid's page is for looking further and for settings. Each card, top to
bottom:

- **The phone:** radio waves while it's connected nearby, how long ago it was last heard from, its battery (yellow in Low
  Power Mode, red when low), and an orange triangle for what `HealthEvaluator.cardWarnings` finds: the issues that
  flag a card, and a change or approval waiting for the phone for 5 minutes. No triangle means all is well; tapping
  it lists what isn't.
- **Today:** a ring of the all-apps limit (`LimitMeter.forCard`, from the plan worked out as the kid's phone does), with
  a mark at its goal: green up to it, yellow after. Without a goal it's blue, then orange, then red; without an all-apps
  limit it's the day's total alone. Below, the other limits, the least left first: three, or more with room, with
  "Self-approved more time today" above them.
- **Now** (`LiveStatus`) and the **last hour** (`RecentUse`: the day's blocks by their share in it, yesterday's too just
  after midnight), with its most used apps: three, or up to six with room. Use too brief to round to a minute says
  "Under 1 min"; with the phone used but no listed app's use for the hour, it shows "—". When the phone wasn't used in the hour, **Today** shows instead: the day's total (the ring's, `DayTotal`) and the apps used most today.
- **Policies:** the one in effect and until when, what's next (`UpNext`: the end of the Downtime that's on, else the next
  whole-phone Downtime to start or scheduled policy to take effect within a day), and the favorites as buttons, which
  apply, change and end an override from here ("Overrides"). They're 34 pt tall, to leave room for the limits, and
  take taps over 44.

What's about the family rather than one kid sits behind one button beside the title bar's bug: a triangle
for no connection to iCloud or an old build, a spinner for a long sync alone. The night's rest (`Overnight`) is on the
kid's page, for any day.

#### A kid's page

`KidDayView`. What a parent needs of the day fits one iPhone screen without scrolling, with one request waiting and two
approvals; more of those push the rest down. The title bar has the gear (the same menu as the Kids screen's), the day
(tap it to pick one) and arrows to the days beside it. Then, top to bottom:

- **Requests:** each one waiting, tinted, with Decline, Change and Approve; under them a row for each approval of the day,
  a parent's or the kid's own ("Self-approved"), with how much, by whom and when. A tap opens the request in full, with
  Change and End now while it runs. No card without either.
- **Policies** (`KidCardPolicies`, as on the Kids screen), today only; its first line opens the Schedule.
- **Now and limits:** the app in use, the phone's connection, battery and warnings, the all-apps limit as a ring, and three
  other limits as bars with a mark at the goal. An earlier day shows what was used by its end, by the policy then.
- **Timeline:** one axis (`DayAxis`, 6 AM to midnight, earlier when the phone was used earlier) for the policy
  (`Schedule.band`: what applied until now, then what's scheduled), the place, use by hour (`InUseStrip`), and a row for
  each app or website with its minutes: five, and the rest behind Show more. Use is one blue; the Place band says where.

### 4.9 Kid UI

A plain status screen: Screen Time access, monitoring, last upload, and how long one more minute lasts (§15.5), which
the kid sets (it lets one app through for a few minutes, once a day, so it isn't a parent control). It
links to the kid's Apps (used in the last 30 days, each to its details), the day's timeline and Time by category
(built from this phone's App Group as parents see it), the Screen Time section (limits, Always Allowed and Blocked,
ask to always allow), and Report a problem. Setup is for a parent: Screen Time permission, joining the family, the
and the app scan.

**Parent controls** are locked once the phone has the family's link key (§17): the app scan,
choosing ScreenThyme, starting monitoring and Debug. Each of them let a kid get around enforcement: a "ScreenThyme"
pick of other apps let them through every shield, Debug's Stop monitoring stopped every activity with no alert, a scan that left an app out unshielded it. A parent unlocks them from their own phone, nearby
(Settings › Kids › the kid › Unlock), for 15 minutes (`ParentUnlock`, `LinkUnlock`); only a parent's phone sends it,
so there's no request to approve by mistake. The kid's phone keeps the unlock in memory and times it by its own clock
from when it arrived, so it locks when ScreenThyme leaves the foreground, and setting the clock only ends it sooner.
Locking goes back to the top of the screen. Each unlock goes in the journal and in heartbeats
(`Heartbeat.lastParentUnlock`), so the other parent sees it. Camera matching needs a parent anyway and stays open.
Before the link key arrives (first setup) and in single-phone test mode they're open. Debug holds the wake alarm's state, Apple's report for a day (to
compare with ours), the data access test, raw usage, the Places test, uploads, battery use, the journal,
Permissions and CloudKit records.

### 4.10 Our own battery cost

Each extension callback and app wake ends by reading the process's kernel counters (`task_info` `TASK_POWER_INFO_V2`
`task_energy`, in nanojoules, plus `getrusage` CPU time) into a per-day ledger in the App Group (`EnergyMeter`,
`EnergyLedger`). The day's `EnergyReport` rides along with uploads, at most once an hour (a ping or Upload now brings
the numbers up to then), and once more after the day ends. The phone's battery level is in the heartbeat. Parents see the battery on the kid card while it's under two hours old, and energy under the
kid's Health, as mWh and, for known batteries, % of a full charge. Not counted: work iOS does for us in its own
processes (Screen Time's usage tracking, CloudKit transfers, `locationd`), and anything a process uses after its last
sample.

Measured at 2-minute wakes: the monitor extension used 2–6 J a day on each kid phone (6–37 mJ per callback), about
0.02% of an iPhone SE's charge; the app used 10–190 J. Wakes come only while the phone is in use, when the screen
draws far more, so the alarm now wakes every minute of use.

## 5. Architecture and project layout

**One app with two roles**, chosen at first launch ("This is a kid's phone" / "This is a parent's phone"): one set of
entitlements, one bundle ID family, simpler provisioning. The layout is in CLAUDE.md.

- **Targets:** the app; `ThymeMonitor` (DeviceActivityMonitor: capture, rules, enforcement, upload); `ThymeReport`
  (DeviceActivityReport, ExtensionKit: Apple's numbers); `ThymeShield` (ShieldConfiguration:
  the block page); `ThymeShieldAction` (ShieldAction: its buttons).
- **ThymeKit** (`ThymeCore`) holds the logic with Swift Testing tests and no Screen Time or CloudKit imports; `Shared/`
  is compiled into the app and the monitor extension; the app targets are thin.
- **Capabilities:** Family Controls and the `family-controls.app-and-website-usage` entitlement (app and monitor
  extension), App Groups, iCloud/CloudKit, Push Notifications, Background Modes (remote notifications, background
  fetch).
- **Deployment target:** iOS 26.4. Swift 6 language mode. Xcode 27.2 (its `devicectl` copies only from an App Group's
  `Library/`, so app files live in `Library/ScreenThyme/`).
- **No third-party dependencies**, and no SwiftData: parents' mirror and the App Group are plain JSON and JSONL files.

## 6. Status

**Built and working on the family's phones:** capture with data access and the one-minute wake alarm; reconstruction,
timeline, calendar, categories and heatmaps; CloudKit family sharing and the parents' mirror; alerts with visible
pushes on the owner's phone; heartbeats, pings and health alerts; enforcement (Downtime, limits, Always Allowed,
Blocked, restrictions, groups, temporary changes, change history); schedules of modes; the app scan and matching from Apple's lists;
ask for more time and ask to always allow; app details; the nearby link over Wi-Fi and Bluetooth; bug reports
with "fixed" pushes; family places and use by location; energy and battery reports; single-phone test mode, the
replay tool and the screen map.

**To verify on phones:**
- A second parent: the participant's silent push → fetch → local notification, and its latency. There's no second
  parent phone yet.
- A week of capture without opening the app (the extension reportedly stops being invoked after several days without
  the host app launching; background refresh and pushes should keep it going).
- Long-session and new-app alerts in real use.
- One more minute (§15.5): whether the submenu sends only its own actions, and whether `.defer` opens the app once the
  stores stop shielding it.
- Nearby (§17): peer-to-peer Wi-Fi with no network joined, and an offline request → approval → the app unblocking.
- Places (§19): whether a child account can grant Always location, iOS's "keep allowing Always?" prompts, and
  `locationd`'s battery cost (Settings › Battery).
- Schedules: the mode now on the Kids card agreeing with where the kid really is, for a mode at a place and one
  within some miles.
- Self-approval and End now (§15.11, §15.12): the alert's push, the kid's phone picking up an end at its next wake,
  and an ended limit grant shielding again.

**To build:**
- Token expiry: nothing handles `TokenExpiryMessage` (iOS 26.5) or prompts a rescan when tokens stop working.
- Time zone changes and DST: day keys and Downtime windows use the phone's calendar; nothing handles or tests a
  change of zone.
- Nearby gaps (§17): parents forwarding a kid's records to CloudKit, parent-to-parent sync, and offline `Rule`
  deletions.
- Bug reports (§18): a report whose issue was opened but whose answer was lost is filed again (a duplicate issue).
- Places (§19): rules by place; decide whether the kid's Debug › Places test stays.
- Cleanup once every kid phone has run it: the retired `tm` matcher's stop (`RetiredTokenMatcher`), the retired
  overflow stores' emptying (journal note "cleared retired overflow stores"), and `CLMonitor`'s retirement
  (`retireMonitor`).

## 7. Testing

- **Unit tests** (ThymeKit, `swift test` on the Mac): journal and outbox, ladder and calibration, reconstruction and
  check-ins, rules, enforcement planning, shield budget, token matching, policy changes and temporary
  changes, app details, the link protocol, places, bug reports, energy, replay and the rest of ThymeCore.
- **Ground truth:** the kid phone's Debug screen shows Apple's report extension next to our numbers.
- **Device tests:** the real kid phones are the only true test environment. The Simulator gets no DeviceActivity
  fires and has no iCloud account.
- **The screen map** (`Tools/ScreenMap`, `ScreenTour`): Simulator screenshots of every screen from test data,
  published to GitHub Pages.

### 7.1 Single-phone test mode (debug builds)

- **Authorization mode:** `.individual` instead of `.child`, so an adult's phone captures its own use. Capture is the
  same; parent approval and undeletability are `.child`-only.
- **Identity override:** "Upload as kid: …" sets the `kidID` on everything the phone uploads; each fake kid has its
  own `Kid` record with `isTest`.
- **Role switch:** the same install switches between kid and parent, so the phone can view its own data after a
  CloudKit round trip. A phone set up as a kid's enters test mode only from the welcome screen, so a kid can't make
  their phone a parent's.
- Test data goes to the CloudKit **development** environment only.

### 7.2 Replay tool

For developing the parent side and the reconstruction without waiting for live use (`ThymeKit/Replay`, Debug →
Replay).

- **Sources:** a day of this phone's journal (also exportable as a trace file for test fixtures), or a synthetic day:
  school day (with visits, for Places), fast app switching, bedtime violation, catch-up burst.
- **Settings:** the kid (any, or a new test kid), the day (a time shift), speed (instant, real time, 60×), and where
  it goes: "This phone only" (works in the Simulator without iCloud) or iCloud.
- Replay exercises the pipeline after capture: sync, reconstruction, rules, UI, alerts. It doesn't test DeviceActivity
  itself, and replayed tokens render only on the phone that recorded them.

## 8. Operations (family-only)

- Builds are Xcode development builds on registered devices; kid phones need Developer Mode. Development profiles
  expire after about a year (each install starts a new one): rebuild and install over the app. Don't delete it
  first: an update keeps the App Group, the app's data and the Screen Time authorization, and deleting loses them.
  An expired build's extensions don't run, so a kid phone captures nothing until it's reinstalled.
- **Install only from a branch that contains the latest `main`**: several sessions install on the kid phones, and an
  older build silently undoes `main`'s work there.
- Bumping the mirror's snapshot version, or changing a stored type, needs every phone updated: old builds ignore new
  policy fields (an old kid build enforces a window for some apps as whole-phone Downtime; an old parent build drops
  groups when it saves).
- After each iOS update, check the health screen; a rescan can re-issue every token (§15.6).
- Device logs (`log collect`) and copied App Groups hold private data: delete them after use.

## 9. Risks

| Risk | Mitigation |
|---|---|
| Apple ends development-build data access, or changes it | Capture depends on it entirely; health alerts say when it's gone |
| A parent configures Screen Time for the kid in Settings, taking data access back | The extension alerts at the first refused fetch (§16); the recovery steps are in §16 |
| iOS drops the wake alarm or misses its midnight restart | App re-registration, the extension's rebuild, `startDayIfNeeded` at any callback, health alerts for missing activities |
| Apps installed since Apple's lists last ran have no token, so can't be shielded one by one | The lists run at every launch and background refresh; category limits and Downtime cover them meanwhile; the kid card counts apps with no token |
| Tokens re-issued by a rescan | Policies follow an app to its new token (§15.3) |
| Kid goes offline to avoid reporting | Data queues and arrives later; staleness alert; the nearby link |

## 10. Open questions

- Which waking hours each kid's staleness rule should use.
- Whether places become a regular feature (rules by place) or stay a test (§19).

## 11. Picker and registration behaviour

- "All Apps & Categories" (`FamilyActivitySelection(includeEntireCategory: true)`) returns individual tokens: on the
  first adult phone 222 apps, 297 websites and 13 categories. It leaves out Settings and Safari (and maybe Find My,
  Clock, Fitness); the picker lists Safari when searched for by name.
- "FamilyControlsAgent" (the approval sheet) shows up in Apple's report as an app.
- `DeviceActivityCenter.stopMonitoring([])` stops **every** activity. Only `Roller.registerAll` does that, on purpose.
- On an adult phone, `.individual` authorization succeeded despite an `authorizationConflict` error, probably from
  another Screen Time app.
- On the adult test phone report tokens compared equal to the scan's; on a `.child` phone with data access they don't
  (§15.6).

## 12. Never register many events

With ~7,300 registered events on a kid's iPhone SE, `UsageTrackingAgent` grew to ~1.7 GB and was killed by jetsam
(`JETSAM_REASON_MEMORY_HIGHWATER`) every 1–2 minutes, so no thresholds were delivered. The same daemon enforces
Screen Time limits. An iPhone 17 survived 19,600 events, but only thanks to its memory. With rolling registrations the
daemon sits at ~8–21 MB; a post-registration replay can spike it (once 286 MB, recovered), so registrations stay
rare. Hence one activity with 20 events (§4.1), and per-limit activities with one event each (§15.2).

## 13. Capture with Apple's data access

| Question | Result |
|---|---|
| Entitlement `family-controls.app-and-website-usage` for development builds | granted to our team; it must be on the app and the monitor extension |
| `approvedWithDataAccess` on a US account | works on an adult (`.individual`) and a child (`.child`) phone, after one re-request (no new prompt type) |
| `DeviceActivityData.activityData(...)` | exact per-app seconds with bundle IDs and domains (no display names, no tokens), including Safari and Settings; hourly is the finest segment; 0.1 s in the app |
| From the monitor extension, in the background | 0.04 s on an iPhone SE; `activitySegments` is declared in the SwiftUI overlay, so `import SwiftUI` |
| `FamilyActivityData` (Debug › Family data spike, a kid's phone, Nov 2026) | `visitedWebDomains`, `installedApplications` and `activityCategories` give every item's name (domain, bundle ID, category) **and its token**, with no picker. Every token was byte for byte the scan's, every token-pairing match agreed, and a visited-websites token shields. Apps and categories are instant. `visitedWebDomains` takes 9–10 s on every call, in a new process or the same one (no caching), once 84 s, and sometimes never returns, even with the app in front. Once stuck it stays stuck for every caller, even a new process (45+ minutes once, until the phone restarted), while apps, categories and capture's `activityData` carry on. It needs a timeout and a retry hours later. The earlier "hangs for 90+ s" was probably that. Gives tokens and matches (§15.3) |

**Pickups and notifications** come in the same fetch: per hour, `firstPickup` and `totalPickupsWithoutApplicationActivity`;
per app, `numberOfPickups` (a pickup is filed under the first app used after it) and `numberOfNotifications`.
Websites and categories have neither. They are filled in under data access, outside Apple's report extension (checked
on a kid's phone, Nov 2026). An hour's first pickup reads as the hour's start when the phone was already in use then;
`longestActivity` mostly reads 0 and isn't used. The kid's phone sends them as one `PickupReport` per day, overwritten
when its counts change and sent with the fires, at most once an hour (its last counts go after midnight). It names each app by bundle ID too: an app with notifications but no
use has no item yet (its first use makes one, with a "new app" alert).

So the only thresholds are the wake alarm's (§4.1): each wake fetches today's data and uploads the difference since
the last fetch as samples. New apps, Safari and Settings are covered without a scan. Per-app thresholds were removed
(history before `a860884`); old journals' `i.<itemUUID>.<minute>` fires are ignored.

**Hours Apple takes back.** Apple's hourly data can drop an hour it already counted and bring it back hours later. The
Sampler's snapshot (App Group `sampler-snapshot.json`), which the Enforcer counts today's use from and the next
fetch takes its differences from, keeps each hour and item at the highest a fetch today gave it
(`HourlyTotals.keepingHighest`). Kept as fetched, the dropped hour lowered today's count, so a limit blocked late,
and its return read as new use, a second sample of it. The cost: an hour Apple lowers because it had over-counted
stays at the higher value, so a limit can block a little early.

## 14. Rules and alerts delivery

- Silent pushes are rationed: one delivered new rules to the kid app within ~2 minutes once, then nothing for a
  deletion. So rules reach the extension only through the `RuleSet.<kid>` fetch (§4.3), saved to App Group
  `rules.json` under a lock (`KidSync.saveRules`). Parents must publish the rule set after every rule change.
- The owner's banners need the `alerts-visible` subscription; `modifySubscriptions` reports per-subscription failures
  only in its results, so every launch checks each one (§4.3).

## 15. Enforcement: ScreenThyme replaces Apple's Screen Time limits

Granting ScreenThyme data access resets the kid's Apple Downtime, App Limits and Always Allowed; restoring them takes
the data back (§16). So ScreenThyme rebuilds the limits. Nothing usage-based stays Apple's.

### 15.1 Model (ThymeCore, synced as one `Policy.<kid id>` record)

| Part | Meaning |
|---|---|
| Downtime windows | name, start/end minute (may wrap midnight), weekdays (of the day the window starts), and optionally items: none means the whole phone (§15.8) |
| Always Allowed | apps, websites, categories or groups exempt from Downtime and limits |
| Uncounted | some of Always Allowed whose use is left out of the day's total (below); leaving Always Allowed leaves it too |
| Websites inside apps | an app and the websites it opens in its own browser, which follow the app's rules (§15.3) |
| App limits | name, items (apps, websites, categories, groups) or **all apps**, minutes per day, optional per-weekday minutes, optional goal ("Adaptive goals") |
| Limit warnings | percentages of a limit's day, for every limit |
| Blocked | items never allowed |
| Groups | the parents' own categories (§15.8) |
| Schedule | modes, each with times, an optional geofence and a family policy, whose utilization and prohibited categories are enforced while it's in effect ("Schedule and modes", "Utilization", "Family policies") |
| Restrictions | App Store (install, delete, in-app purchases, password, max rating), media (explicit, movie/TV ratings, books, Apple Music), web filter (unrestricted / limit adult with allow and block lists / allowed sites only), Siri, Game Center (multiplayer, friends), account and passcode locks, cellular locks, automatic date and time |
| Temporary changes | §15.10 |

Targets are scanned items with tokens (§15.3); items from Apple's data have no tokens.

**Uncounted** changes no shield: Always Allowed already passes Downtime and limits. It changes the numbers. The day's
total (`DayTotal`: the kid card's "Today", the day and category screens) and the phone-wide daily-threshold alert
(`RuleEngine`) leave out what Uncounted apps held, by the all-apps count (`Policy.uncountedSeconds`, from
`EnforcementPlanner.totalSeconds`). The total ladder counts all activity, so their Apple seconds come off its minutes
too. Each app's own time, its blocks on the timeline, its category's time and the heatmap still show it.

**More time:** the kid's `TimeRequest` (an item or none, the reason, 5 minutes to 4 hours on a stepper
(`MoreTime.steps`) or the rest of today / until Downtime ends, and an optional note) becomes an Alert. A parent
approves the amount asked or changes it, saved as `TimeGrant.<request id>`.
- For a limit, a grant that names an app (or category) lets only that through for its minutes of use (an app with its
  own websites, §15.3 `AppWebsites`): the limit stays used up for everything else, its category and all-apps shields
  leave the app out, and its use still counts. One that names nothing (an all-apps limit's category shield) adds minutes to the limit today, counted from the limit's use
  when it's applied if that was past the limit (`AppliedGrant.baselineSeconds`, `EnforcementPlanner.budget`): 15
  minutes given at 50 of a 30-minute limit run to 65, not 45.
- For Downtime, one that names an app lets only that app through; one that names nothing pauses Downtime on the whole
  phone for that many minutes of the clock, or until the window ends.
- Grants on scanned items with no match, and on the whole phone, run by the clock: Apple's data has no usage for them.
- The alert names what the time is for ("only" for one app, "for everything it counts" for none); parents' Alerts
  list shows what was asked and what was given (`MoreTime.outcome`).

### 15.2 Kid phone

- `EnforcementPlanner` (pure, ThymeCore) computes what should be blocked now from the policy (`Policy.resolved`,
  `Policy.current(at:)`), the clock, today's per-item use (`UsageSnapshot`), limit fires and applied grants: Downtime
  on or off and its exceptions, Downtime for some apps, exhausted limits, blocked items.
- `Enforcer` (Shared) applies the plan to ManagedSettings stores: `restrictions` (restrictions plus blocked items),
  `downtime` (`shield.applicationCategories = .all(except: allowed)`, the same for web), `downtime.some` (§15.8) and
  `limits` (exhausted limits' apps, websites and categories, minus Always Allowed). iOS shows the union.
- DeviceActivity activities (≤ 20 in all, with the wake alarm): one per Downtime window `dt.<id8>` (split `.a`/`.b`
  when it wraps midnight); one per limit `lim.<id8>` with one event at its budget (limit plus grants) over the
  limit's tokens; `om.end` for one more minute (§15.5). Interval starts and ends and limit fires call the Enforcer.
  **Every wake also reconciles**, so a missed callback corrects itself within a minute of use. The Enforcer runs off
  the main thread: registering activities blocks in a synchronous call to Apple's usage-tracking service, which once
  got the app killed by the watchdog.
- **All-apps limits** count Apple's per-app use, less Always Allowed, ScreenThyme, Phone and websites mirrored by
  apps (`WebMirror`), and shield `.all(except: allowed)` in `limits`, like Downtime. They get no `lim.` activity (an
  event over all activity can't leave out Always Allowed), so the wakes end them. Their shield names only a category,
  so one more minute or a request is for the whole phone.
- **A limit whose categories hold an Always Allowed app, or that names one itself** (`namesAlwaysAllowed`) gets no `lim.` activity either, and an earlier fire that day
  is ignored: iOS's event would count that app and end the limit early. The wakes end it, up to a minute of use late
  (`EnforcementPlanner.eventCountsAlwaysAllowed`). An unmatched scanned app has no known category, so an Always
  Allowed one still counts in the event.
- A matched scanned item uses its match's numbers; a scanned category counts through its match's name
  (`EnforcementPlanner.categoryNames`). `.all(except:)` takes apps only, so an allowed category lets through the
  scanned apps matched to its apps; unmatched ones stay shielded.
- **Limit warnings:** each reconcile (so every wake) gives the kid's phone a local notification ("15 min left: Social")
  for a limit not yet used up whose use reached one of the policy's percentages of today's budget (`LimitWarning`,
  `Policy.limitWarningPercents`, the same for every limit): the highest reached, once a day, remembered with the budget in
  `EnforcementDayState.limitWarnings`, so more time starts them over. The kid app asks for
  notifications at launch once the policy has warnings and a limit; heartbeats then carry the answer, and parents are
  alerted when it's off.
- The block page (ShieldConfiguration extension) reads App Group `enforcement.json` to say why: "Downtime until 7:00",
  "Time limit: Social (1 h)", "Not allowed". iOS 26 draws the primary button much lighter than the color given, so
  its label is dark. The secondary button opens ScreenThyme (§15.4), or while one more minute is left, a submenu
  (§15.5).
- The policy, rules and answers arrive by name at wakes and app launches (§4.3), plus the kid app's zone fetch on
  silent pushes and the nearby link (§17).

### 15.3 The app scan

- **Apple's lists** (`InventoryRefresh`, logic in ThymeCore's `FamilyInventory`): under data access,
  `FamilyActivityData` lists every installed app, recently visited website and category with its name and its
  token, byte for byte the picker's (§13). At every launch and background refresh the kid's phone makes each one's
  scanned item, the one a scan would make (the same id), and matches it (`TokenMatching.apply`), so new apps and
  websites need no scan. It never drops a token. Apple's service behind the lists can stop
  answering for every caller for 20+ minutes (websites most often, apps too), and a call can't be cancelled: launch
  never waits on a refresh, each list is waited for 20 s (websites 60 s), and a list still waiting keeps another call
  to it from starting. Websites take about 10 s even when well, so they're listed at most hourly. It also saves ScreenThyme's own token when no scan picked
  one, and its apps list is the last import heartbeats report (§15.6). The journal notes each list ("inventory: …");
  Debug shows when they last ran. The scan below stays as the way back.
- On the kid's phone a parent selects All Apps & Categories once: a token for every installed app, website and
  category, each a `TrackedItem` with identifier `token:<hash>` and no name (`TrackedItem.isScanned`). A second pick
  of ScreenThyme alone gives its own token, which Downtime and limits always let through (`exempt-tokens.json`).
  The pick must be one app, no categories or websites, and the Enforcer ignores a file with more (an older build took
  any pick). It's a parent control (§4.9): once at setup, again only if its token stops working.
  Apps installed later are covered by their category until Apple's lists (or the next scan) give their token.
- The shield extensions can read the App Group but the configuration one can't write it; the action extension can.
- A press on a category shield (Downtime's `.all(except:)`, category limits) calls
  `handle(action:for: ActivityCategoryToken)`: the category, not the app.
- **Shield caps:** a store's `shield.applications` or `webDomains` with more than 50 tokens shields nothing; an
  `.all(except:)` or `.specific(_:except:)` list takes at most 50 exceptions; and 50 apps (and 50 websites) shielded
  one by one is the cap for all stores together. Downtime shields every category except Always Allowed: no app
  list, so no cap. Blocked, Downtime for some apps and exhausted limits share the 50 (`ShieldBudget`): past it, the
  apps used most recently today, and any other that's opened moves up at the next wake. The limit editor warns past
  50 apps. The overflow stores of older builds (`limits.2` …) are emptied once per phone (App Group
  `retired-stores-cleared.json`).
- **Websites inside apps** (`Policy.inAppSites`, `InAppSites`): website shields go by the site, not the app showing
  it, so Downtime's "every website but Always Allowed" blocked amazon.com inside Libby (its Kindle checkout) though
  Libby was allowed. Parents list an app (scanned) and the websites it opens (scanned, from Apple's visited-websites
  list; each with its subdomains, "www." dropped), on the Screen Time screen. The planner adds
  them to the "everything but" and category shields' exceptions wherever the app goes through: Always Allowed,
  grants, one more minute. Only as exceptions: Blocked, a limit or a Downtime window naming the site itself still
  shields its token, in every app and browser (it isn't made Always Allowed). Their use still counts. iOS can't scope a website exception to one app, so a browser that's let through too (Safari, if
  Always Allowed) opens the site as well; a shielded browser doesn't.
- **A website shielded by its token shields the app it belongs to** (`AppWebsites`). A limit naming Instagram,
  www.instagram.com and l.instagram.com kept the app blocked after a grant for it: the grant lifted the app's token,
  but iOS's policy daemon (dmd) still found Instagram "Shielded", by the associated sites it lists for each app. iOS then
  shows its own "Restricted" page (blue hourglass, OK closes the app): it asks our shield extension only for an app an
  app or category shield names, and logs `ShieldError` for the rest. Category shields of websites don't do it: in
  Downtime's "every website but what's allowed", Always Allowed apps with sites of their own stayed open. So a pass for
  an app (a grant, one more minute; over a limit, Downtime for some apps, a prohibited category or Blocked) lets its
  own websites through with it, Safari's copy too while it lasts. A grant's minutes count the websites' use with the
  app's (`AppliedGrant.sitesBaselineSeconds`; a grant applied by an older build counts the app's only). No API lists
  an app's associated sites: they're guessed by name, a website whose domain's name (instagram in l.instagram.com) is a
  word of the app's bundle ID after its developer, or Apple's name for the app unless that's only the developer's
  ("Google" for com.google.GoogleMobile). Apple's own apps have none. A rule that names the site but gives the app no
  pass (Blocked naming only the site, another used-up limit) still blocks the app. Always Allowed doesn't do this yet: a rule naming an allowed app's website still blocks the app.
- **A rescan can re-issue every token.** A scan drops only tokens the last scan picked, and a token picked again goes
  back to its item, match and all (tokens picked in Ask for more time are kept). Items it didn't pick lose their
  token but keep their match, so they say what they were. Policies follow an app to its new token
  (`Policy.followingNewTokens`: a scanned item with a token matched to the same app replaces the old one), on the kid's
  phone when it enforces and on parents' phones when they show or save the policy. Items with no new token to follow
  show under "No longer on the phone", by their match's name, and parents can remove them.
- Parents pick scanned items by `Label`, sorted and searched by their match's name; unmatched ones are listed apart.

### 15.4 Ask for more time in ScreenThyme

The block page's "Ask for more time" opens ScreenThyme (`openParentalControlsApp`, iOS 26.5). Just before, the action
extension writes what was blocked (`ask.json`: item and category ids), and the app shows `AskForTimeView`:
- From a limit or Blocked page the app is known. From a Downtime page only the category is, so the kid picks the app
  in Apple's picker; its token matches a scanned item, or becomes one.
- How much (`MoreTimePicker`) and an optional note. With no app chosen, Downtime pauses for the whole phone.
- The screen uploads the request (and sends it nearby) and checks for the answer every 5 s while open. ScreenThyme is
  exempt from Downtime through the scan's ScreenThyme pick.
- **Ask to always allow:** the Screen Time section's "Ask to always allow an app" picks an app the same way and sends
  a request with reason `BlockReason.alwaysAllow`. The parent's row offers Always allow / Decline; approving saves the
  policy with the app Always Allowed (and no longer Blocked, `Policy.applying`) before the grant, which lets nothing
  through by itself.

### 15.5 One more minute

From a Downtime or limit block page the kid can let the app through without asking, like Apple's. The kid's phone
sets how long (1–5 minutes, default 1; `SharedConfig.extraMinutes`); past 1 the item reads "N more minutes". "Ask for
more time" opens a submenu (`secondaryButtonSubmenuItems`, iOS 26.4): **One more minute** / **Ask a parent**. Once
used, the button asks straight away. Never for Blocked apps.
- The press decides what is lifted (`ShieldContext.requestScope`): an app shielded by itself lets that app through; a
  category shield lets the category through; Downtime's shield names no app, so Downtime pauses for the whole phone.
  Once a day per app, or for Downtime once per window (`EnforcementDayState.canTakeExtraMinute`). The block page
  computes the menu for what its press will name (`ShieldContext.pressed`). A window that runs past midnight counts
  as one: the new day's state keeps the night before's Downtime ones (`EnforcementDayState.current`), and a window's
  count runs from the start of its occurrence (`Policy.downtimeStart`), not midnight: one taken before midnight still
  counts the next morning, and one from the morning end of last night's window leaves tonight's free.
- The ShieldAction extension records an `ExtraMinute` in `enforcement-state.json`, runs the `Enforcer` (it compiles
  the Enforcer and `UsageSnapshot`, without Apple's data or SwiftUI), and answers `.defer`, so iOS re-evaluates the
  shield and opens the app.
- Shielded again by `om.end`: schedules count whole minutes and last at least 15, so it's a ~16-minute interval whose
  end warning falls at the first whole minute after the extra time ends; any wake after it also reshields.
- No alert to parents. Each use is journaled and kept as an `ExtraMinuteUse` (App Group `Outbox/extra-minutes.jsonl`),
  uploaded and sent nearby, so an app's details show it on parents' phones.

### 15.6 Matching scanned tokens to Apple's data (`TokenMatching`)

Apple's lists (§15.3) give each installed app, visited website and category its token and its identifier at once, so
each scanned item is matched to the item for its bundle ID, domain or category name (`TokenMatching.apply`). A scanned
item matched elsewhere before loses that match.
- Only scanned items with a token count as matched (`TokenMatching.matchedIDs`): a scan can re-issue every token, and
  a tokenless item's match only says its app needs matching again, to the new token.
- Kid heartbeats carry the last import of Apple's apps list (`Heartbeat.lastTokenPairing`, named for the matching it
  replaced). Apps used lately that no scanned item matches and that an import since didn't match
  (`TokenMatching.unmatched`'s `toScan`) aren't installed: Apple files a website's time under its App Store app too, so
  both phones count their time as the website's (`WebMirror.mirrored`), and parents no longer see them listed. Apps
  nothing blocks (`BuiltInApps.unblockable`: Phone, Settings, Compass, the Screen Time unlock screen) are left out.
- Before Apple's lists, a kid's phone matched tokens itself: one report per bit of each scanned item's number,
  filtered by the scan's tokens, drew QR codes of what it saw, read back from screenshots or by a parent's camera
  over the nearby link. Apple's lists made that unneeded and it was removed, with the minute-of-use matcher before it
  (`tm`, stopped at launch with the old files by `RetiredTokenMatcher`); both are in the git history.

### 15.7 Change history

Every Save on the policy screen that changes something also saves a `PolicyChange.<uuid>`: the kid, the time, the
parent's name (from Settings, else "Parent A"/"Parent B") and the policy before and after. It keeps whole policies, so
it names apps as they're named now (`PolicyEdit.between` diffs them). Screen Time → Change history lists a kid's
changes with each parent's answers to requests, by day, opening on the latest. Only parents' phones read it.

### 15.8 Groups and Downtime for some apps

- **Groups** (`ItemGroup`, `Policy.groups`): a name and apps, websites and Apple's categories. An app may be in
  several; groups don't nest. Limits, Always Allowed, Blocked and Downtime windows name groups by id beside items, so
  a change to a group changes everything that uses it. `Policy.resolved` replaces group ids with their items for the
  planner, Enforcer and block page. Deleting a group removes its uses.
  On screen they're **lists**, beside Always Allowed, Uncounted, Blocked and Websites inside apps in the Screen Time
  screen's one Lists section ("Add list"); the code and stored data keep the name group.
- **Downtime for some apps:** a window with items blocks only those. Whole-phone Downtime is the first window that's
  on; every window for some apps that's on is applied at once (`EnforcementPlan.scopedDowntime`) in `downtime.some`:
  app and website tokens one by one, categories as `.specific(except:)` Always Allowed and granted apps. A window of an
  emptied group blocks nothing (`Policy.downtimeItems`). Its shields name the app or category, so a request or one
  more minute lets just that through until the window ends. Grants and minutes are per window occurrence
  (`AppliedGrant.windowStart`).
- Excepted apps are shared across the windows that are on: an app granted in one passes another's categories too
  (not its own token shield). Rare, and accepted.

### 15.9 An app's details

One screen per app or website (`AppDetailsView`, logic in ThymeCore's `AppDetails`), the same on parents' phones and
the kid's: whether it's blocked now and why; its use (today, yesterday, 7 and 30 days, a daily average, a 30-day
chart and a heatmap); the groups, Always Allowed and Blocked lists it's in; the Downtime windows and limits that cover
it (itself, a group, its category, or the whole phone); the last 30 days' requests and one more minutes for it or its
category; its alert rules; its summary (§4.5), bundle ID, category and match; and Where it was used (§19). Raw usage opens the raw
list narrowed to the app.
- A matched app is two items, Apple's (usage) and the scan's (the token the policy names); the details cover both and
  every category item for its category.
- Parents open it from a kid's day, Apps seen, Always Allowed and Blocked; the kid from Apps and the Screen Time
  lists.
- Parents' phones work out "blocked now" from what has synced, with `EnforcementPlanner`; the kid's phone reads its
  applied plan. The kid's phone keeps every answer it applied (App Group `grants.jsonl`).

### 15.10 Temporary changes

Save on the policy screen asks whether the changes are permanent or temporary, for 1–30 days counting today ("Today
only" ends at midnight). A temporary save adds a `TemporaryChange` to the policy (`Policy.temporary`): its id (the
`PolicyChange`'s), the midnight it ends, and the policy before and after.
- **The kid's phone changes back by itself**, offline too: `AppGroup.loadPolicy` returns `Policy.current(at:)`, with
  each ended change undone, so the Enforcer, block page and kid screens all see it; the wake alarm's midnight restart
  reconciles. Parents' phones work it out the same way (`FamilyData.policy(for:)`); their next save drops ended changes.
- **Only what the change changed goes back** (`Policy.reverting`), where it still holds: a window, limit, group or
  app with its own websites (§15.3) it added goes unless edited since, one it removed comes back, one it changed goes
  back field by field; list items and Content & Privacy settings likewise. A merged save (`Policy.merging`) carries an
  edit over the same way (`replaying`), so every field of the policy has to be in there: a test checks. A later save of the same thing wins. Changes ending together unwind latest
  first. Temporary changes follow new tokens like the rest of the policy.
- **Change history:** the save says it's temporary and when it changes back; the change back is its own entry
  (`PolicyRevert`), shown under "Coming up" until then. The policy screen lists pending temporary changes.

### 15.11 Self-approval

When no parent can answer (no signal, nobody picks up), the kid can approve their own request for more time, for
what they asked. It's for real emergencies, and the screen says so bluntly; what keeps it rare is that parents see
every use, not a count.
- **Where:** under a request that's waiting, in Ask for more time and in the kid's Screen Time section: "Can't reach
  a parent? Approve it myself…" opens `SelfApproveView`: the warning, what it would approve, a required reason (at least
  `TimeGrant.minimumSelfApprovalReason` characters) and a second "Is this really an emergency?" confirmation. So the
  parents always got the request first.
- **What:** Downtime and limit requests only (`TimeRequest.canSelfApprove`); never Blocked apps (as with one more
  minute) or Always Allow, which changes the policy.
- **How:** a `TimeGrant` the kid's phone writes itself, with `selfApproval` (the reason) and `by` the kid's name. The
  Enforcer applies it like a parent's answer; `Enforcer.apply` refuses a request that already has one, so a parent's
  answer that got there first wins. It's queued in `Outbox/self-grants.jsonl`, uploaded as `TimeGrant.<request id>` (so
  parents' phones see the request as answered) and sent nearby; parents' phones take only self-approved grants from a
  kid's phone.
- **Alert:** "⚠️ <kid> self-approved more time", with what and the reason, at once (pushed like any alert).
- **Parents' phones mark it** in orange: the alert (`TimeGrant.selfApproved(with:from:)` finds its grant by moment), the
  ask alert's outcome ("self-approved, no parent answered"), Change history (with the reason), the app's details and
  the kid's card on Home ("Self-approved more time today"). Usage during the time is recorded as always.
- **Switch and wait:** per kid, on the policy screen's Self-approval section (`Policy.selfApproval`, a
  `SelfApprovalRule`): off, or on after a wait of 0–120 minutes counted from the request. During the wait the kid's
  phone shows a countdown in place of the button (`SelfApproveCountdown`), and only a parent can answer; the parent's
  request row says when the kid can approve it. `ShieldContext.selfApprove` checks the rule again when the kid
  approves; a kid's phone with no policy it can read doesn't allow it. On by default after 10 minutes (`SelfApprovalRule.defaultWaitMinutes`), policies saved before it too. It's in the change history and temporary changes.
- **Limits of the wait:** it's counted on the kid's phone's clock, from the request's time, which that phone stamped:
  moving the clock forward ends it early (Content & Privacy's "Require automatic date and time" prevents that). A
  parent's phone on an older build drops the field when it saves the policy, which then reads as the default.
- **Not yet:** there's no cap on how often. A parent can end it early (§15.12).
- Race: a parent answering in the same seconds overwrites the `TimeGrant` record; the kid's phone keeps what it
  applied first and the alert stays.

### 15.12 Ending or changing more time early

A parent can end any approval that may still be running, theirs, another parent's or the kid's own, or change how long
it lasts, longer or shorter.
- **Where:** Alerts › "More time running now" (approvals today still within their minutes of the clock, or for the
  rest of the day or window: `TimeGrant.mightBeRunning`), and an app's details under More time. "End now" asks first.
  Past its minutes of the clock, use may still be running (two hours of extra use can take longer than two hours), so
  while the grant `mayStillChange` (approved today, not ended) Change and End now also show on its row under Answered
  and in the app's details.
- **How:** the parent saves the same `TimeGrant.<request id>` again with `endedAt` and `endedBy`; everything else
  stays, so a self-approval stays marked. It goes nearby too. The kid's phone fetches today's approvals that haven't ended by
  name at its wakes (`KidSync.runningGrants`, `TimeGrant.mayStillChange`, with the policy; past their minutes too, as a
  change may have made them longer), and `Enforcer.apply` records the end on the grant it
  applied and reconciles: from `endedAt` the grant lets nothing through (`EnforcementPlanner.isLeft`). A limit grant
  for no app (extra minutes on the limit) keeps only the minutes of the clock it ran, at most its own, so the limit
  is used up again at once unless other time is left.
- An end is final: a parent's mirror doesn't take a copy without it over one with it (the kid's phone resends its
  self-approvals nearby).
- Shown as "‹parent› ended it early" in Alerts, Change history, the app's details and the kid's Screen Time section.
- **Change** (beside End now, the request's stepper): the parent saves the same record again with the new `minutes`
  and `changed` (when, by whom, and the minutes first given, `givenMinutes`, so the answer still reads as given). The
  new minutes count as if given so from the start: from the grant's baseline use for an app, from when it was applied
  on the clock, added to the limit for a limit grant for no app. So a length below what's been used ends it at once
  (allowed: the parent can't see the use exactly, and that's what End now does too). It travels like an end, and
  `AppliedGrant.update(from:)` takes it on the kid's phone, keeping `appliedAt`, the baseline and the window. Copies
  rank by `TimeGrant.latest`: ended first, then the latest change, so a resent self-approval undoes neither; on the
  kid's phone a change after an end is ignored. More time asks for Face ID (§15.16), less doesn't. Shown as
  "‹parent› changed it to 45 minutes" in Alerts, Change history, the app's details, the day's events and the kid's
  Screen Time section.

### 15.13 Mandatory breaks (retired)

A kid's policy had a break rule (`Policy.breaks`, a `BreakRule`): after `useMinutes` of use with no rest of
`breakMinutes`, a break of `breakMinutes`. Family policies' utilization ("Utilization") replaced it: the rule is no
longer edited or enforced, and stays in `Policy` only so old saves and their change history still read ("Turned breaks
on"). A kid's Screen Time screen has no Breaks section, and the kid's row on Settings no longer says "breaks".

### Utilization

A family policy can limit how much of the time the phone is used (`FamilyPolicy.utilization`, a `Utilization`):
`percent` of any `windowMinutes` of the clock, a **rolling** window, 5–100% in steps of 5 over 15 minutes to 4 hours.
100% (the default, and every policy saved before) is no limit. The kid's phone enforces the utilization of the family
policy in effect (`ModeNow.policy`: the mode's, else Default's) itself, with breaks; it needs neither the internet
nor a parent's phone once the policy has arrived.
- **What it means:** at 75% of an hour, no hour may hold more than 45 minutes of use. 45 minutes in a row mean a
  15-minute break. 30 minutes, a 10-minute rest and 15 more mean a 5-minute break: the hour up to then holds 15
  minutes of rest. After a break, use goes on as the window's oldest use leaves it, and the next break comes when the
  window holds its budget again, as long as the rest that is about to leave it: the same 45-on, 15-off when used without
  a rest.
- **Counting (`BreakTracker`, in `EnforcementDayState.breaks`):** use as all-apps limits count it (Apple's per-app use
  minus Always Allowed, ScreenThyme, Phone and mirrored apps). Each reconcile takes in the count's growth as a stretch
  of use ending at the wake, from the wake before at the earliest, and no more than the clock time between them:
  more is Apple's numbers coming late for use at unknown times, left out in the kid's favour (packed into a short
  span it would keep the window full long after, breaks chained one after another). The first wake on a phone only takes the count; a count restarting lower
  starts over from there. Use older than 4 hours is dropped. The tracker carries past midnight (`startDay`: Apple's
  count starts again from 0), so an hour from 23:30 to 00:30 is one hour.
- **Starting and ending:** at a wake, if the window holds its budget (to half a second), the break lasts until the
  window, sliding on with no more use, starts to let go of use while holding no more than the budget (`breakEnd`). A
  break is never longer than the rule's rest (window less budget, `BreakTracker.longest`, which with no more use than
  the clock's the window never asks for anyway), and one shorter than a minute isn't started: while use goes on as older use leaves the window, it stays at its budget
  and Apple's numbers move by seconds; the most a window then holds is about a minute over. A wake with no new use
  starts a break too when the window is full (after a break cut short, or when a stricter rule came).
- **A break ends with its rule:** nothing wakes the extension when a mode ends, and during a break there's no use to,
  so a break ends by the schedule's next change at the latest (`Schedule.nextChange`: the end of the mode in effect, or
  the start of one above it; outside every mode, of any), and its `brk.end` alarm comes then. A wake that finds another
  rule in effect ends the break at once and decides afresh; one that finds the same rule starts it again to its own
  end. Reaching or leaving a place reconciles from the app (`PlaceWatcher`), so a geofenced mode's break ends
  with the crossing, or, on leaving, once the place stops counting (**On time**).
- **During a break:** use (what a grant or one more minute lets through) doesn't count against the window, nor does
  the part of a wake's use that falls in it.
- **Which one:** `Enforcer.utilizationNow` takes the kid's schedule from the stored policy (temporary changes
  applied), where the phone is (`KnownLocation.latest` from its own place events, read only when a mode has a geofence,
  and only the file's last 256 KB, `JSONLinesFile.readTail`: it's never trimmed)
  and the stored family policies (App Group `family-policies.json`); `ModeNow.utilization` gives the limit of the one
  in effect, none for a deleted policy. A policy that's off takes no breaks. The tracker keeps the rule of the last wake;
  the planner shields a break only while there is one, so a parent choosing No limit lifts it at the next reconcile
  (the change's arrival reconciles).
- **Arriving:** `KidSync` fetches by name the family policies the schedule uses (Default's and every mode's, so a mode
  starting needs no internet) at each wake, and the kid app saves them from its zone fetch; the file keeps only the
  ones the schedule uses. A change of utilization reconciles at once. A parent's phone nearby also sends them
  (`LinkBundle.familyPolicies`, §17), so a change reaches the kid without the internet.
- **Shield, block page, ending, more time:** as before (`EnforcementPlan.breakTime`): the `breaks` store shields
  every category but `breakExceptions`; the block page says "Time for a break, until …" (`BlockReason.breakTime`);
  `brk.end` ends it with no use; a request, self-approval or one more minute naming an app lets it through, naming
  nothing lifts the break while it has time left; one more minute is once per break.
- **Screens:** Settings › Policies › a policy › Utilization (`UtilizationSection`): **Use** ("No limit" or "75% of the
  time") and **Measured over** ("Any 1 hour"), each saved at once like the categories; the policies list puts it first
  in each row's summary ("75% of each hour · Prohibits Games"). The kid's own Screen Time shows the utilization in
  effect and the window's use ("32 min of 45 min used in the last 1 hour"). Parents' phones don't see the kid's breaks
  yet: the state stays on the kid's phone.

### 15.14 Custom categories

- Apple's categories, as the parents sort them (`CustomCategories`): a group per Apple category (`ItemGroup.category`),
  holding Apple's category items for it (`items`, its own and scanned ones) and the apps and websites moved into it
  from another (`moved`, Apple's items). Ids are stable (kid + name), so parents' phones agree. A parent's phone sets
  them up at launch for kids with a policy, and for every kid when Settings › Categories opens
  (`Policy.withCustomCategories`):
  one per category the kid's phone has seen, and every use of an Apple category in Downtime, limits, Always Allowed,
  Uncounted and Blocked (and what temporary changes change back to) then names its custom category. The parents' own
  groups keep Apple's categories (groups don't nest); those stand for the custom ones anyway.
- Settings › Categories, the family's one Categories screen (a kid's Screen Time screen has none: categories are the
  family's), lists each with the use over the last 7, 30 or 365 days (`CategoryRange`, Week by default) of every kid
  or one, added up (`FamilyCategoryList`: a browser's time on websites is the sites', and the same app on two kids'
  phones is one row, by bundle ID or domain). A year is 365 day files a kid, so the totals are worked out off the main
  thread when a filter or the data changes (`CategoryTallies`, reading the files without rewriting them,
  `DayRecordFile.read`), a week at a time, so `WebMirror`'s one-week tests leave out only the weeks an app's use
  was its website's; the heading says the first day kept when the phone has less. Each opens to its apps and
  websites, most used first; a tap moves one to another category for every kid, saved at once. A Screen Time draft
  open meanwhile follows it (`Policy.keepingCategories`), so saving the draft doesn't undo a category edit. Moves are in the
  change history (`PolicyEdit.categoryMove`). Pickers offer the custom categories, not Apple's.
- Moves are the family's, not one kid's (`FamilyCategoryMoves`): an app or website, by bundle ID or domain, is in the
  same custom category for every kid. Each kid's policy keeps its own copy (what its phone enforces, so kid phones
  are unchanged): a move saves every kid's policy that has the app (`Policy.withFamilyMoves`, adding the category
  where that kid's phone hasn't seen it), and set-up gives a kid the family's moves for apps it starts using later.
  The family's moves are read back from the policies: where they disagree (moves made before they were shared), a
  move beats none and the newest policy's wins.
- Enforcement never goes by Apple's categories alone. A moved app counts with its new category (`categorizing`),
  is shielded by its token with it (`Policy.resolved(items:)` adds the moved-in apps and the scanned items holding
  their tokens wherever their category is named), and is let through its Apple category's shields (`movedOut`, as
  `.specific(except:)`). iOS's threshold event can't leave an app out of a category, so a limit whose categories lost
  an app gets none: the wakes end it from our own count, up to a minute late (`EnforcementPlanner.eventMiscounts`).
- A kid's phone on an older build sees the groups as plain groups of Apple's categories: what it enforced before,
  without the moves.
- **Names and the family's own categories.** A category group's `category` is its key (Apple's name, which
  `TrackedItem.category`, moves and counting go by); its `name` is what screens show, and parents can change it
  (Rename, in a category on the Categories screen; empty goes back to the key). Parents can also add categories of
  their own (`ItemGroup.isOwn`): a group whose key is the name it was made with and that holds only apps moved in.
  Its apps leave their Apple categories like any move, and rules name it like any custom category;
  `Policy.resolved(items:)` takes the keys of the custom categories a rule names as well as Apple's category items,
  since an own category has none. Shielding goes by the moved apps' tokens, one by one, so it draws on
  `ShieldBudget`'s 50 apps and 50 websites where one of Apple's categories costs a single token. Names and own
  categories are the family's (`FamilyCategories`, read from the policies, newest wins; `Policy.withFamilyCategories`
  at set-up), saved to every kid's policy at once; adding, renaming and removing one (its apps go back, rules stop
  naming it) ask for Face ID (§15.16). Renames and removals are in the change history
  (`PolicyEdit.categoryRenamed`, `.categoriesRemoved`). A renamed Apple category shows Apple's name under the
  parents' on the Categories screen; the block page and kids' token labels still show Apple's.
- **Hidden.** Every family has a category of its own called Hidden (`CustomCategories.hiddenKey`), for ads, trackers
  and sign-in pages, which Apple reports as websites of their own. It's fixed: it can't be renamed or removed, and no
  other category can take its name. Hiding an app or website is moving it there, for every kid (its details screen's
  Hide from lists, or Hidden in a Move to menu on the Categories screen); showing it again moves it back to Apple's
  category. Like any move it asks for Face ID, is in each kid's change history (`PolicyEdit.categoryMove`), leaves
  its Apple category's shields (`movedOut`; a whole-phone Downtime still covers it), and rules can name Hidden like any
  category (it starts out allowed in every family policy). A limit that names a hidden item (itself, or through
  Hidden) gets no iOS threshold event, which would count its real use (`eventMiscounts`): our own count, which leaves
  it out, decides, so a limit on Hidden never runs out. Lists leave its apps and
  websites out (`FamilyCategoryMoves.isHidden`): a day's apps, the kid card's top three, the Day timeline's lanes,
  Time by category, the kid's Apps, the family policy screen's examples. The Categories screen lists Hidden like any
  other category (sorted with the rest, "Not counted" in place of its time, no rename or remove), with every app and
  website in it: Show in lists, or a move to another category, shows one again. Their time counts nowhere: category totals (`CategoryUsage.build`), limit counts
  (`EnforcementPlanner.seconds(of:)`, `totalSeconds`, on the kid's phone too) and the day's total (`DayTotal`, and
  the kid phone's daily-total alerts, which read the web mirror when anything is hidden, `Policy.hidesAnything`) leave
  the Hidden category's apps out, as Uncounted does. A hidden website isn't
  taken off its browser's time: nearly all of an ad site's time is inside another app, which Apple counts as that
  app's (`BrowserSites.attributed` takes 99.7–100% of it off), and day totals leave websites out anyway.
  Hiding was a flag before (`AppNames.hidden`, now `legacyHidden`): a parent's phone moves those into Hidden once at
  launch, then saves the names without them. Old Alerts › Edits entries for hiding stay (`AppLookChange.hidden`).
- **A whole plan at once** (development): a parent's phone launched with `-applyCategoryPlan` applies
  Documents/category-plan.json (`CategoryPlan`: names, own categories, moves by kind and identifier, hidden: moves to
  Hidden) to
  every kid with a policy, skipping Face ID like `-addTestRules`, then deletes the file. A move's `to` is a key or a
  new name; mistakes (an unknown category, a name taken) apply nothing.

### Adaptive goals

A limit can have a **goal** below it (`AppLimit.goal`, a `LimitGoal`: minutes, `failDecrement`, `successIncrement`).
A day whose use passes the goal takes the decrement off the limit from the next day, never below the goal; a day at the
goal or under puts the increment back, never above the limit parents set. `AppLimit.minutes` stay what parents set.
- **One reduction per goal:** what's kept is not the adapted limit but how much comes off, so the same cut applies to
  every weekday's own minutes (`AppLimit.adapted`), each stopping at the goal. It's at most what brings the longest
  weekday to the goal (`largestReduction`); a shorter weekday can sit at the goal while the cut is still larger, and
  then takes more than one met day to rise. A weekday at or under the goal stays as it is.
- **Judged on the kid's phone** (`LimitGoalState`, App Group `limit-goals.json`, written only by the Enforcer): each
  reconcile notes the day's use so far (`EnforcementPlan.used`, so by the limit's own count; use on extra time counts),
  the limit and the goal. The first reconcile of a later day judges it, before the new day's first plan. A limit
  without its goal, or off, at the day's last count isn't judged that day.
- **No data, no judgment:** a day is noted only when Apple's data for that day is in (`UsageSnapshot.day`), so a phone
  that was off or lost data access changes nothing, rather than passing for a goal met.
- **Enforcing:** `Policy.adapted` gives the planner the lowered minutes, so budgets, warnings, iOS's events, the block
  page and grants all follow. Never save an adapted policy.
- **Syncing:** each judged day is a `LimitGoalDay` (by CloudKit and nearby), with the reduction before and after.
  Parents' phones take today's reduction from the last one before today (`reduction(for:on:)`), and an earlier day's
  the same way. Until the kid's phone is used after midnight they still show the day before's.
- **Starting over:** records and state go by the goal's own id. Turning a goal off, saving, and turning it on makes a
  new one, from the full limit; editing its numbers, or a temporary change that removes it for some days, doesn't.
  Reinstalling ScreenThyme on the kid's phone loses the state, so it starts over too.
- **Screens:** Settings › Kids › the kid › Screen Time › a limit has **Adaptive goal** and **Goal history** (chart and
  days); the limits list, an app's details, new-app alerts and the kid's own Screen Time say "Limit 1 h 0 min · Goal
  30 min · Now 45 min", and there a limit opens its goal's history (`LimitGoalView`).
- A parent's phone on a build without goals drops them when it saves the kid's policy.

### Schedule and modes

Rulesets (Weekday, Weekend, Travel: Downtime, limits, warnings, breaks and Blocked for some days each, one in effect
each day) were replaced by a schedule of modes. A kid has one schedule (`Policy.schedule`, `Schedule`), with modes
like Swimming (Tue–Fri 15:30–16:45, at the Rec Center) or Skiing (Fri 12–15 and Sat Sun 9–15, within 2 miles of the
resort). Each mode can use one of the family's policies ("Family policies"), and so can **Default**, the rest of the
time; the kid's phone enforces the policy of the one in effect: its **utilization** ("Utilization") and its prohibited **categories** ("Family policies"). On
screen, modes are called **scheduled policies** ("Add scheduled policy"), and the time outside them all is
**Default**; the code and synced records keep the names `ScheduleMode` and `Policy.schedule`. A parent can put a favorite
policy in place of all of it for a while ("Overrides").
- **Model (`ThymeCore/Schedule`):** a `ScheduleMode` has a name, `times` (`ModeTime`: start and end minute, past
  midnight when the end is earlier, on weekdays of the day it starts; none means every day, as for Downtime) and an
  optional `ModeGeofence`: a family place (§19), and either inside its own fence (`miles` nil) or within `miles` of its
  centre (½ to 50). Its `policy` is a `FamilyPolicy` id, or nil for none; a deleted policy stays named (shown as
  deleted) until a parent chooses another. `Schedule.defaultPolicy` is Default's, the same way. `ModeNow.policy` is
  the mode in effect's (none for a mode without one, whatever Default's), or outside every mode Default's.
- **In effect (`Schedule.now`):** the top mode scheduled now whose geofence holds the phone; the order is the
  priority. Outside every mode the kid is in **Default** (`Schedule.defaultModeName`; it was called Normal). The modes above it that are
  scheduled but whose place the phone isn't at (or isn't known to be at) come back as `ModeNow.elsewhere`, so screens
  can say why.
- **Where the phone is (`KnownLocation.latest`):** from the same crossings and visits as Places (`PlaceStays`): the
  latest stay, still going or ended within 10 minutes (iOS reports leaving 1–5 minutes late); a family place's stay
  gives the place and its centre, a visit elsewhere its coordinates. On the move, or with location off, it's unknown
  and geofenced modes aren't in effect. Parents' phones use the kid's uploaded events; the kid's phone its own
  (`Places/events.jsonl`). No new fences: "within X miles" is checked against those coordinates. When modes get rules,
  the kid's phone may need fences of X miles to hear about crossings promptly.
- **Saving:** the schedule is part of the policy, so it syncs with it, saves with Face ID, permanent or for some days,
  merges field by field (`replaying`: modes by id, then their order, and the default policy on its own), and has change
  history entries (mode added, removed, changed, reordered, default policy changed; places and policies named by the
  parents' mirror).
- **Screens:** the Kids screen's card shows the mode now, until when and what's next (`UpNext`); a kid's page shows the day's
  slots (`Schedule.slots`, last night's carrying over), the one now marked, each with a geofence marked with whether
  it applied (`Schedule.application`: when it was in effect, by the kid's stays as `KnownLocation.latest` would have
  seen them, and if never, why), and links to the Schedule; Settings › Kids
  › the kid › Schedule (`ScheduleView`) shows the mode now, Default's policy and the modes in order (Edit to reorder, swipe to delete),
  each in a sheet (`ModeEditor`: name, times, where, policy; a time pushes `ModeTimeEditor`). A policy's own screen
  (Settings › Policies › the policy) lists the kids' modes and Defaults that use it. The kid's own phone shows its
  mode at the top of Screen Time.
- **Old policies:** a policy saved with rulesets loads with the rules of the one in effect on most weekdays (Weekday,
  which kept the rules' own ids, wherever a parent moved it; the first on a tie) as its own, every day, and with what
  any ruleset blocked added to Blocked, so nothing blocked before is let through. A ruleset chosen for some days ends.
  The next save drops the rulesets. The change history still shows old saves' ruleset edits (each ruleset's own,
  "Weekend: Changed limit …", rulesets added, removed, renamed or moved to other days, a ruleset chosen for some days):
  a `PolicyChange` keeps the rulesets its policies were saved with as `beforeRuleSets` and `afterRuleSets`
  (`LegacyRuleSets`, saved under those keys from then on, never in a `Policy`), and compares them ruleset by ruleset.
  A save whose edits this build can't tell shows "Changed settings this version no longer shows".

#### The family's lists

Always Allowed, Uncounted and Blocked are set once per kid, and a family mostly wants them alike. Each kid's entries
have ids of their own (a scanned item's identifier is its token's hash), so they compare by what they stand for
(`FamilyEntry`): an app's bundle ID or a website's domain (a scanned item's, through its match), one of Apple's
categories by name (its item, or the custom category for it), a group of the parents' own by name.
- **Highlighting** (`FamilyListComparison`): a list's screen, on a parent's phone, marks in orange each entry another
  kid's list leaves out ("Not for ‹kid›"), and lists under "Not for ‹kid›" what other kids' lists hold that this
  kid's doesn't. A kid counts only for entries their phone has (a scanned item with a token matched to it, the group,
  the custom category; for Uncounted, Always Allowed for them): a kid without an app isn't out of step for not listing
  it. Entries no longer on the phone and unmatched scans aren't compared. Screen Time's rows count the differences. The
  family is the kids with a policy, test kids only beside a test kid.
- **Changing for everyone:** swipes on a highlighted row add it for the kids who lack it, or remove it here or for
  all; on a "Not for" row, add it here or take it off theirs. Edit has a switch, "Also for ‹the others›", that makes
  each tick and untick for them too. Other kids' changes are `FamilyListEdit`s beside the draft (the opposite of one
  undoes it), made on each kid's own entry for it (`FamilyMember.applying`; skipped where their phone hasn't got it),
  listed on Save under "Also for ‹kid›" and saved with the same choice, permanent or temporary, one policy save and
  change history entry per kid. Revert drops them with the draft.

### 15.16 Face ID for policy changes

The family's settings change on a parent's phone only with the parent's face (`PolicyEditLock`,
`AppModel.unlockPolicyEdits`): a kid holding a parent's unlocked phone can't change anything. Face ID (Touch ID on a
phone with a home button) comes first for:
- Save on a kid's policy and Schedule screens; approving a request (more time, or always allowing an app) and
  changing running more time to longer; unlocking a kid phone's parent controls (§17).
- Every change to a family policy ("Family policies"): adding, renaming, its utilization, each category, deleting.
  Renaming asks too, though it changes nothing enforced: one rule for every change is easier to trust, and it's
  once per foreground anyway.
- Categories (§15.14): adding, renaming, removing, moving an app or website (hiding one too: a move to Hidden). An
  app's or website's name and icon (`AppNames`, `AppIcon`): either could hide what an app is.
- Alerts (adding, editing, deleting a rule: deleting one would stop an alert about the kid), the family's places
  (their geofences place schedules), where bug reports go (`IssueTracker`) and inviting someone to the family (whoever
  joins can read and change everything).

What only takes away doesn't ask: declining a request, ending more time early or making it shorter, locking parent
controls. Nor does this phone's own settings screen (the parent's name, nearby link, notifications, test mode). Once
it matches, more changes need nothing more until ScreenThyme leaves the foreground, which locking the phone does too;
it's kept in memory only.
- **Not the passcode:** a kid may know a parent's passcode, so the prompt has no "Enter Password". When Face ID is
  locked out after too many tries the save is refused until the phone is unlocked with its passcode, which turns
  Face ID back on. Turning Face ID off for ScreenThyme in Settings asks nothing, so then it's refused too, until it's
  turned back on. Only a phone with no Face ID or Touch ID set up asks for its passcode, and one with no passcode asks
  nothing.
- A refused or cancelled change keeps the old value: Save keeps the draft, and the rule and place editors stay open;
  a picker that saves at once (a family policy's) shows the old setting again, and a name field its old name.
  Setting up what a newer build adds to a policy (custom categories, §15.14) changes no rule and saves without
  asking.

### 15.17 Has it arrived? (`PolicyReceipt`)

Kids' phones say what they've taken in, so parents can tell a change that's on its way from one that's in force.
- **Kid phone:** one `PolicyReceipt`, in every heartbeat (`Heartbeat.receipt`): the stored policy's `updatedAt` (as the parent saved it)
  and when it arrived, and the answers it applied in the last 3 days (request id, when). `KidSync.pendingReceipt`
  notes it from the App Group (`policy.json`, the Enforcer's state) into `policy-receipt.json`. A change is itself
  something to upload: the extension sends a heartbeat for it right after the wake's upload and fetch, the app after its
  own fetch, else it goes with the next upload. While parents' phones may run builds that don't read it there, a change
  also goes as a record of its own, `PolicyReceipt.<kid id>`, and nearby in `LinkBundle.receipts`. A first receipt doesn't know when its policy came.
- **Parent phones:** `PolicyDelivery.status` compares it with the mirror: the latest save is on the phone once the
  receipt's `policyUpdatedAt` is as new (a receipt newer than the mirror counts; copies of one save's time can be up
  to 3 ms apart, `Date.isLaterSave`), each parent's answer once it's listed; today's answers not listed are waiting,
  older ones unknown. A phone sending no receipts (an older build) is unknown and never warns. Change history says "On ‹kid›'s phone at …" or "Not on ‹kid›'s phone yet" under the
  latest change and each answer; the kid's card shows its orange triangle for it after 5 minutes.
- **Notifying:** after 15 minutes the latest save, or an approval not ended early, is a `HealthIssue.changeNotReceived`
  (urgent), notified once per change by `notifyHealthIssues` until the receipt catches up. A parent's phone checks
  only when it refreshes, so the parent who saves or approves also schedules a local notification for 15 minutes
  later, called off at a refresh that finds it arrived; the other parent's phone notifies at its next refresh.

### 15.18 The Alerts screen's parts

A parent's Alerts tab is in five parts, chosen with chips at the top (`AlertsView`, `ThymeCore/Alerts/AlertFeed`):
- **Edits:** every kid's saved changes and temporary changes changing back, newest first (`FamilyData.familyHistory`);
  under "All", also parents' changes to apps' names and icons (`FamilyData.appLookChanges`, §4.5).
  Answers are under Requests; each kid's Change history still has both.
- **Requests:** today's open requests to answer, time running now, then answered requests with their outcome. Alerts
  sent with a request, or with a kid's own approval, show only here (`AlertFeed.alerts`). A request with no answer
  by midnight has **expired** (`TimeRequest.state`): the kid's phone fetches answers only to today's requests, so an
  answer would change nothing. It's listed with the answered ones as "Expired", not "Declined", and never counts as
  new. Nothing is saved when it expires, so no parent's phone has to be open at midnight.
- **Alerts:** every other `AlertRecord`, except first uses.
- **New:** the "New app used" rule's alerts (`AlertFeed.newApps`: by the rule's kind, or for a deleted rule by the
  body's words, `RuleEngine.firstUse`). Each row is the app or website itself: icon, name, summary (§4.5), category,
  the App Store's age rating and the limits that count it (`AppDetails.limits`), and opens its details. A phone that
  saved its seen dates before this part existed starts New at Alerts' date, so an update doesn't make them all new.
- **Bugs:** the family's bug reports (§18).
- **What's new:** each part counts items newer than when this phone last showed that part (`AlertSeen`, in
  UserDefaults: each parent's own, nothing syncs; a first start counts everything before it as seen), leaving out
  this parent's own (by `senderName`, or a report filed on this phone) and what's still to come. Opening a part,
  leaving it or data arriving while it's on screen marks it seen; its new rows keep a dot until then. The tab's
  badge, and the Kids screen's bell, is the sum. Issues are listed at most every 5 minutes while the app is open (`AlertFeedState`).

### Family policies

A **family policy** (`FamilyPolicy`, `ThymeCore/Model/FamilyPolicy.swift`) is named and global: shared by every kid,
not one kid's like `Policy`. It holds a setting for each category, keyed by the category's key (Apple's name, or a
family category's key, which renaming keeps, §15.14): `allowed` or `prohibited`. A category the policy doesn't name,
one added after it was saved say, is allowed (`FamilyPolicy.defaultSetting`). Names are one per policy, case and
spacing ignored (`FamilyPolicies.isTaken`).
- **Utilization:** a policy also says how much of the time the phone can be used ("Utilization"), the one part
  enforced: the kid's phone takes breaks by the policy in effect.
- **Editing:** parents add, rename, edit and delete them under ScreenThyme › Settings › Policies
  (`FamilyPoliciesView`), and give one to each of a kid's modes (`ScheduleMode.policy`) and to Default
  (`Schedule.defaultPolicy`, "Schedule and modes").
- **Prohibited categories** are shielded on the kid's phone while the policy is in effect (`ModeNow.familyPolicy`,
  found as for utilization by `Enforcer.modeNow`; a kid's policy that's off enforces none):
  - **What:** each prohibited key's custom category in the kid's policy (Apple's category items and the apps moved
    in, with their scanned tokens), or with none yet, Apple's category items and the scanned ones matched to them
    (`Policy.prohibitedItems`). A key the kid's phone has never seen shields nothing until inventory brings it in.
    Planned as `EnforcementPlan.prohibited` (the policy, the mode's name, until the schedule's next change, items and
    exceptions), applied in a `prohibited` store like Downtime for some apps (§15.8): categories as
    `.specific(except:)` Always Allowed, grants and apps moved out; the family's own categories by their apps' tokens,
    within `ShieldBudget`'s cap.
  - **Getting past:** Always Allowed, ScreenThyme and Phone pass. Otherwise only by asking, as for Blocked: the
    block page says "Not allowed", "‹app› isn't allowed during Swimming, until 4:45 PM" ("now" for Default), and
    offers no one more minute (`canTakeExtraMinute`); requests carry `BlockReason.prohibited(<policy id>)` and the
    kid may approve their own (§15.11). A grant naming an app or a category lets that through; one naming nothing
    lifts every prohibited category. A grant ends with the mode it was given in (`AppliedGrant.modeUntil`), even
    when a later stretch has the same policy; "Until the scheduled policy ends" is its choice with no amount.
  - **On time:** nothing wakes the extension when a mode starts or ends, so while a policy the schedule uses
    enforces anything the Enforcer keeps a `mode.next` alarm at the schedule's next change, as `brk.end` does
    (`Enforcer.modeChanged`: a call within 30 s of a whole minute counts as at it, as DeviceActivity can call early).
    Crossing a geofenced mode's place reconciles from the app (`PlaceWatcher`). A place just left still counts for 10
    minutes (`KnownLocation.recent`), so `mode.next` is then set for when it stops, if that's before the schedule's
    next change.
  - **Screens:** the kid's Screen Time shows **Not allowed now** with the categories; an app's details say "Not
    allowed during Swimming until …" (worked out on parents' phones from the synced schedule, places and policies,
    `FamilyData.policyInEffect`); a request reads "for an app ‹policy› doesn't allow".
- **Face ID:** every change (adding, renaming, utilization, a category, deleting) asks first, once per foreground,
  as a kid's policy's Save does (§15.16); refused, nothing is saved and the screen shows the old value.
- **Sync:** one record each, `FamilyPolicy.<id>`, belonging to no kid; phones get them with the zone's changes and
  keep the newer copy of each by `updatedAt`. Saves merge onto iCloud's copy as a kid's policy's do
  (`PolicySaves`): `FamilyPolicySaves` saves with `.ifServerRecordUnchanged`, and when another parent saved since this
  phone's copy, keeps the name, the utilization and each category the other changed (`FamilyPolicy.merging`), stamped later than
  both. Saves run one at a time, so quick taps each find the one before in iCloud; offline ones wait with the copy
  they started from. Deleting marks it (`deletedAt`) and saves it like any edit rather than deleting the record, so
  a deletion made offline goes out later, and a deletion on either phone stands over an edit.
- **Categories shown:** Apple's 13 and the family's own (`FamilyPolicies.categories`), by the family's names.

### Overrides

A parent can apply one of the family's **favorite** policies to a kid for a while, in place of the kid's schedule:
Homework for 2 hours, School until 8 PM, or Lockdown until a parent ends it.
- **Favorites:** `FamilyPolicy.isFavorite`, a switch on the policy's screen (Settings › Policies › the policy ›
  Favorite), saved and merged like its other fields (Face ID first); favorites have a star in the list.
- **Color:** a favorite can have one of a fixed few (`FamilyPolicy.color`, a `PolicyColor`), chosen under Favorite and
  synced by name; a build that doesn't know the name shows none. It colors the favorite's button (the one on now is
  filled in), its star in the list and `OverrideLabel`, on parents' phones and the kid's. Without one, the button is
  the accent color and the rest orange. A parent's phone on an older build drops it when it saves that policy.
- **Where:** on a parent's phone, a button for each favorite on the kid's card on the Kids screen (`KidCardPolicies`)
  and on the kid's page (Kids › the kid), today only. A tap opens `OverrideSheet`: **For** some time from now (30 min to
  8 h), **Until** a time of day (tomorrow's when it has passed today), or **Until I end it**
  (`PolicyOverride.Length`). The kid's phone shows it and obeys; the kid can't start, change or end one.
- **Model:** `Schedule.override`, a `PolicyOverride` (the family policy, its name then, start, end or nil, the
  parent's name), so it travels in the kid's `Policy` record: it saves like any policy edit (`AppModel.save`: Face ID,
  permanent, merged field by field by `replaying`, sent nearby) and the change history says "Applied “Homework” in
  place of the schedule", "Changed when “Homework” ends", "Ended “Homework”" (`PolicyEdit.override`). An ended one
  stays in the record doing nothing until the next.
- **In effect:** while `isInEffect` (before its end, from whenever: the kid's clock may be behind the parent's),
  `Schedule.now` returns it as `ModeNow.override`, with no mode in effect and none elsewhere: `ModeNow.policy` is its
  policy and `ModeNow.name` its name, so everything that follows the mode in effect follows it: the Enforcer's
  utilization and prohibited categories, the block page ("isn't allowed during Homework, until 8:00 PM"),
  `FamilyData.policyInEffect`, a kid's card and Screen Time (`ModeLabel`, on the Schedule screen, shows `OverrideLabel`). `nextChange` is its
  end, so the `mode.next` alarm ends it on time, offline too; with no end, none.
- **Its policy gone:** an override whose family policy is deleted, or isn't on the kid's phone yet, is left out
  (`Schedule.now(…, policies:)`, `override(at:policies:)`): the kid's phone follows the schedule rather than no
  policy, and parents' phones say so. Deleting a policy says which kids it's applied to now go back to their schedule.
- **Getting its policy there:** `Schedule.familyPolicyIDs` includes the override's, so the kid's phone keeps it and
  nearby links send it. When a policy arrives naming a family policy the phone hasn't kept, `KidSync` fetches it in
  the same sync rather than at the next wake.
- **During it:** the kid's page shows which, until when and who applied it, with **Change…** (the same sheet; the new
  end counts from now) and **End now** (asks first; back to the schedule). Tapping another favorite applies that one
  instead. A parent's phone on an older build drops the field when it saves the kid's policy, ending the override.

## 16. Losing data access, and iOS's count restarting

**Apple's Screen Time settings take data access back silently.** When a parent's device sends the kid's Screen Time
settings (even unchanged), `ScreenTimeAgent` requests its own authorization and FamilyControls resets ScreenThyme to
"not determined"; iOS stops our activities. Fires keep coming after the app re-registers, but every fetch fails
`unauthorized`. The extension alerts parents at the first refused fetch (`RuleEngine.accessAlert`, once per loss and
day), and heartbeats report it.

**A new grant can restart iOS's count of today's use lower** (by tens of minutes), while thresholds still replay from
midnight in iOS's count, so an alarm registered above our total would wait that much use for its next wake. A fresh
registration adds **probes** below our total (1, 2, 4, 8, … minutes under it, and minute 1; `p.<minute>`, never
journaled).
iOS replays those it has passed; after 3 s the highest settles `LadderCalibration.offset` (ours minus iOS's), and
the alarm re-registers in iOS's minutes. Fires are journaled as `t.<our minute>`. Replays within 60 s of a
registration only refine the offset. Midnight clears it.

`UsageTrackingAgent` logs "`t.<n>/<activity>/<team>.<bundle id>` has N seconds remaining" for each threshold: the
quickest way to see where iOS's count is.

### Apple's Always Allowed outlives App & Website Activity

The family's Screen Time blueprints stay installed after a data-access grant turns App & Website Activity off:
Always Allowed, bedtime Downtime and usage limits. `ScreenTimeAgent` applies the allowed apps through its own store
(container `com.apple.ScreenTime`, `AllowedAppsStore`), and an app it allows passes every shield, ours included. With
App & Website Activity off, Settings has no Always Allowed list to show, and nothing in our App Group shows it either.
In device logs, `dmd` logs each app's verdict when a shield store changes: "has policy OK", "Shielded" (with its
category) or "is unblockable".

**Setting up a kid's phone** (or fixing one): on a parent's phone, turn the kid's App & Website Activity on, empty
Always Allowed (Phone stays), delete the App Limits and turn Downtime off. That resets ScreenThyme to "not
determined"; on the kid's phone, "Allow Screen Time access", then usage data access (which turns App & Website
Activity off again), then restart.

### iOS repeating minutes already passed

From late November 2026, iOS delivered wake-alarm thresholds that had already fired today again and again, every
second or two for minutes at a time: minutes 1, 2 and 4 about 80 times before minute 7 arrived, with no registration
of ours (no roll, no Enforcer change) in between. About 90% of each hour's fires were repeats, on every kid's phone,
from different days (cause unknown). Each ran the whole wake (Apple's data, rules, shields, upload) and became a
CloudKit record that parents' phones fetched, about 7,000 a day for three kids, though the reconstruction skips a
minute it has seen.

A fire of use at a minute no higher than today's total (`MonitorDayState.totalMinute`) is a repeat (`FireVerdict`):
it isn't journaled, so it's never uploaded, and the wake's work runs for it only when the last wake was a minute or
more ago (`MonitorDayState.lastWakeAt`, set as the fire is classified, so repeats arriving while a wake samples are skipped).
That keeps one wake a minute if iOS restarts its count below ours without a registration to calibrate it, and such a
wake still counts as use for rules (in use during quiet hours, a long session), as every fire did before. Parents lose
nothing: the reconstruction already drops a fire at or below the day's highest minute. A minute counts as seen from
when it's classified new (`classifiedMinute`), since its wake records it only after sampling. The day's repeats are
counted in `monitor-state.json` (`repeatFires`), and the first is noted in the journal; so are ten repeat wakes in a row
with no new minute, once a day, which is what a total stuck above iOS's count would look like.

## 17. Nearby link: family phones talk directly, without the internet

When ScreenThyme is open on a kid's phone and a parent's phone near each other (in a car, on a plane, camping), they
talk directly, so parents see current use and can answer requests with no internet. CloudKit stays the source of
truth: records keep their CloudKit ids, so copies that arrive later overwrite what came nearby.

**The parent's app open; the kid's open or not.** The link starts when the app becomes active (before any network
call). iOS suspends sockets with the app and the monitor extension lives for seconds, so a parent's phone stops at
the background, as does a kid's Wi-Fi side. A kid phone's Bluetooth side stays up (`bluetooth-peripheral`):
- The channel-number characteristic has no stored value, so iOS hands each read to the app: a parent's phone dialing
  wakes a suspended kid app, and relaunches one iOS ended (the peripheral manager's restore identifier;
  `didFinishLaunching` and `launched()` start the link Bluetooth-only when the app is in the background). Not after
  the kid swipes the app away.
- Woken, the kid app holds a background task while the phones trade hellos and bundles. Its bundle carries
  `LinkBundle.bye`, since the parent never notices a channel closed from the kid's side. The parent answers with its
  own bye and closes, drops the Bluetooth connection and dials again at its next scan (≤ 15 s). The answer closes the
  kid's side too, which ends the wake (`NearbyLink.idle`); 20 s at most. A read of the channel number holds the wake
  for up to 5 s until its channel opens, so another connection closing in between doesn't end it. A parent's
  Bluetooth connection silent for 45 s closes anyway (one goodbye in four arrived 2 min late in a test).
- Only what changed: a kid phone remembers what each parent's phone confirmed having (`LinkSentLedger`), so a wake
  sends only newer records. Only a bye marked as the answer to ours (`answersBye`) confirms: two that cross, or a
  connection that ends without the answer, confirm nothing, and the next sends it all again; so does a kid app iOS
  ended (the ledger is in memory).
- Tested with the kid's phone locked, its app in the background (and once ended by iOS) and Wi-Fi off. With a fixed
  20 s wake and the whole bundle each time, the parent got fresh data every ~30 s, and the kid's phone was awake
  ~20 s of each. With the short wake, only what changed (2 records, under 1 KB) and a parent waiting 25 s after a
  close before dialing that phone again, a quick wake takes 3–6 s: over 7 minutes the kid's phone was awake 23% of
  the time, and the parent got fresh data every ~40 s.
- **Open: stalled channels.** About 1 wake in 3 opens a channel that carries nothing for 20–40 s. The parent's hello
  never reaches the kid, and what the kid sent reaches the parent only 8–22 s after the kid closed the channel. The
  20 s limit and the parent's 45 s one end it, and nothing is lost (an unconfirmed wake resends). The delay before
  re-dialing doesn't cause it (stalls came 33–38 s after a close, and a dial 13 s after one was fast). Next: iOS's
  Bluetooth logs from the kid's phone during a stall.
- A scan for a backgrounded iPhone's service also reports other iPhones' backgrounded apps whose ids collide in iOS's
  compressed form; a device without our service twice within a minute is skipped for 10 minutes (once isn't enough: a kid
  phone has none for a moment while it publishes a new channel, as after a relaunch for Bluetooth).
- In the background a kid's phone takes no parent unlock and doesn't sample Apple's data.
- Not done: both phones in the background (the parent's phone waking for a kid's request). It would need a pending
  connection to the kid's phone, which needs Bluetooth pairing, since an unpaired iPhone's address changes about
  every 15 minutes.

**Routes**, both at once with the same protocol (`LinkTransport`):
- Wi-Fi (`NetworkTransport`): Bonjour (`_screenthyme._tcp`) over Network.framework with `includePeerToPeer`, on a
  shared network or peer-to-peer Wi-Fi. A failed browser or listener is replaced.
- Bluetooth (`BluetoothRadio`), for Wi-Fi off: the kid phone publishes an L2CAP channel and advertises a service whose
  one characteristic holds the channel number; the parent scans, reads it and opens the channel. Ids derive from the
  family secret. No pairing (the link encrypts). Tens of KB/s; a first bundle is ~40 KB.
- A phone reachable both ways gets updates on Wi-Fi only (else its oldest connection); the other stays open, idle.
  The parent rescans every 15 s, since a scan reports a phone only once.
- Each phone asks once for Local Network and Bluetooth access. Events go to Application Support/nearby-diagnostics.txt.

**Who talks:** kid phones listen; parent phones browse and dial (`ScreenThyme/Nearby/NearbyLink.swift`).
- Kid → parent: kid, items, epoch, today's and yesterday's fires and samples, a fresh heartbeat (`source: .nearby`),
  alerts, requests and extra-minute uses. Every 15 s the kid sends what changed (`LinkSentFilter`)
  and samples Apple's data every 60 s. The parent ingests it into its mirror and shows a banner for alerts under an
  hour old.
- Parent → kid: the kid's policy (newer `updatedAt` wins), the family policies its schedule uses (Default's and every
  mode's, deleted ones too; newer `updatedAt` wins, and the kid keeps only the ones its stored schedule uses, so the
  policy is saved first), the last rule set this phone published (an older set from a parent nearby can't replace a
  newer one from CloudKit), and answers from the last two days.
- Parent controls (§4.9): a parent's phone sends `.unlock` or `.lock` to one kid's phone at once; the kid's phone
  says whether they're unlocked (`.state`) in every bundle and whenever that changes.

**Pairing is the family zone.** The owner creates `LinkKey.<fixed id>` (32 random bytes, create-only so two launches
can't race); every phone fetches it by name at refresh (`LinkKeyService`), so each needs the internet once. The
protocol (`ThymeCore/Link`, unit-tested):
- Bonjour TXT `f` is a tag derived from the secret, so parents skip other families' services; a kid's service name is
  derived too, so it doesn't name the kid.
- Frames: 4-byte length + AES-GCM. Hellos (role, kid id, name, a fresh 32-byte nonce) are sealed with a key derived
  from the secret. Bundles (lzfse-compressed JSON) use HKDF keys from the secret and both nonces, one per direction,
  with a counter as the GCM nonce, so recorded, replayed, reordered or reflected frames fail. A peer counts as
  connected only after its first bundle opens.
- Trust is CloudKit's: every family phone has the secret, as it has read/write access to the zone.

Works on the family's phones over the home Wi-Fi (connected within a second) and over Bluetooth with Wi-Fi off
(connected 2 s after the parent app opened; updates moved to Wi-Fi when it came back). Not covered: parents don't
forward a kid's records to CloudKit; no parent-to-parent sync; an offline rule deletion reaches the kid through the
rule set but the `Rule` record's deletion needs the network; the owner may get a second banner when the kid's phone
later uploads an alert.

## 18. Bug reports from family phones

Every screen has a bug at the top right (`.bugButton()` beside each `navigationTitle`), and the kid's home screen
links to it. It opens **Report a problem** with a picture of the screen already attached (removable) and that
screen's source file and line. The reporter must choose Bug, Feature or Question, writes what happened (or the idea,
or the question) and adds up to five pictures from Photos (`PhotosPicker`, no photo-library permission). Tapping a
picture opens it to draw on with a pen in one of six colors (red first) and to crop it (Undo, Reset, Cancel, Done); the marks and the crop are applied to the picture that's sent. The phone files a GitHub issue itself; nobody needs a GitHub account.
Beside the bug, an "i" starts that screen's tour, as in Wife360: the screen dims, a spotlight goes round one part at a
time, and a card says what it is (`Walkthrough`, `Walkthroughs`). The card's **More help** opens the screen's written
help, which says more (`ScreenHelp` statics in `ScreenThyme/Help/`). The "i" took the place of the help's question mark:
a third button left no room for the title.
This repository is public, so issues go to a **private** repository: a kid's words and screenshots must not be
published.

**BugFiler.** The filing, the screens above and the push workflow are the BugFiler package (private,
github.com/danfoygel/bugfiler, version 0.3 in `project.yml` and `ThymeBugs/Package.swift`), extracted from
ScreenThyme's own. `AppModel` owns one `BugFiler` (`AppModel+BugReports`), in its `.dedicated` mode: the family's
repository holds only its reports. ScreenThyme's settings for it (`BugReports`: its marker name, the triage labels and the Feature kind's prompt)
are in the `ThymeBugs` package, apart from ThymeKit, which stays free of BugFiler.

- **Where:** a parent enters the repository (`owner/name`) and a fine-grained token in Settings › Bug reports, saved as
  `IssueTracker.<fixed id>` in the family zone. Each phone fetches it by name whenever it files or lists
  (`IssueTrackerService`), and points the filer at that repository. Every family phone can read the token, so scope
  it to that repository with Issues read and write. Older builds also need Contents read and write, for their
  screenshots and push tokens.
- **Screenshots:** each picture is shrunk to at most 2000 px as JPEG, which drops location metadata. It's uploaded
  with GitHub's user-attachments upload (the call `gh issue create --attach` makes), which needs the token's account
  to have the Write role. In a private repository only people who can see it can see them. If GitHub refuses the
  upload, the picture is committed under `reports/<day>-<id8>/` instead, as older builds always did.
- **The issue:** labeled by its kind with GitHub's default labels (`bug`, `enhancement`, `question`; reports queued
  before kinds have none). Title `<reporter>: <first line>`. Body:
  - their words and the pictures;
  - a table: time, screen, app version, iOS and phone model (BugFiler's), then role, build date and commit and family;
    on a kid's phone Screen Time access, monitoring, last wake, backlog and uploads (working, or failing since when
    and what failed last); on a parent's the number of kids and saves
    waiting for the internet; phones nearby;
  - yesterday's and today's journal notes, collapsed ("Recent log");
  - a hidden `<!-- screenthyme-fixed {...} -->` marker naming the report and the phone, with its push target.
- **Queue:** reports wait in Application Support (`BugReports/`, BugFiler's `ReportQueue`), sent at once, then at
  every launch, background refresh and visit to the screen, until filed. Each upload is saved as it succeeds, so a
  retry skips pictures already sent. Filing stops at the first failure and says why ("Waiting for the internet",
  "Waiting for a parent to set up bug reports", GitHub's message). The last 20 filed reports stay listed.
  - **No duplicates:** the time an issue was asked for is saved first. If the answer is lost, the next attempt looks
    for an issue with the report's marker, a minute later, before opening another.
  - **Older builds' queue:** the first launch on BugFiler converts `reports.json` once (`LegacyBugReports`). The
    reporter, screenshots, log, uploads (as their `?raw=true` addresses), issue, error and fix carry over; the kid's
    id goes in `userInfo` and the phone's id is kept as `deviceID`.
- **Closed:** when an issue is closed, the phone that filed it gets a push quoting the reporter's first line and
  saying whether a fix is on the way (closed as completed: "It will be fixed in the next update"; for an idea "on the
  way", for a question "answered") or it was closed without a fix (not planned, a duplicate). A workflow in the bug repository sends it to APNs (`Tools/BugPush`, BugFiler's
  `notify-closed`, with the family's APNs key as secrets).
  - **The push target** (device token, topic, environment) is in each issue's marker. When the phone's token
    changes, BugFiler rewrites its open issues' markers.
  - **Older issues** name only the phone: the workflow reads its token from `phones/<id>.json`, where older builds
    saved it. The phone's id (`bugReportPhoneID`) is unchanged, so those still match.
  - The phone also looks its issues up (at most every 30 minutes, or on pull to refresh) to show "Fix coming",
    "Fixed" or "Closed".
  - **On the phone:** a fixed report says "Fix coming" until the phone runs a build containing the fix, then "Fixed",
    with a "Fixed in this update" banner (BugFiler 0.4.0). The build's newest main commit date (`AppBuild.mainDate`,
    from "Stamp the build") is compared with when the fix reached main: bugflow's "✅ Fixed" comment says, else the
    issue's closing time. The parent's Alerts › Bugs compares the family's issues with the parent's own build.
- **The family's list:** a parent's Alerts › Bugs (§15.18) lists every family phone's issues (`BugFiler.issues`, pull
  requests left out), with the triage labels as a status ("Triaged: fix planned", "Being fixed", "Fix ready for
  review"), and this phone's reports still waiting. A kid's phone lists only its own, under Report a problem.
  Tapping a filed one opens it in the app (`IssueView`): GitHub's rendering, pictures and replies included, from
  short-lived signed addresses, with no JavaScript.
- **Simulator:** the `-pretendGitHub` launch argument files to a GitHub in memory (BugFiler's `PretendGitHub`), with
  two example issues, so filing and the lists can be seen with no token.
- **Not covered:** the picture can't show Apple's own views (the report extension's, the pickers).

## 19. Where apps get used: places

Goal: say where each app was used ("YouTube: 50 min at home, 12 at school") without hurting the kid's battery.

- **No periodic fixes.** The monitor extension can't get location (~3 s per callback, a fix takes 5–30 s, extensions
  can't ask for access), and fixes from the app every minute would need continuous background location.
- **Instead, where the phone was, joined to the timeline afterwards.** iOS watches visits
  (`CLLocationManager.startMonitoringVisits`) and circular regions (`startMonitoring(for: CLCircularRegion)`,
  `didDetermineState`, 20 at most) itself, and wakes or relaunches the app only at a visit or crossing: a few times a
  day, no location background mode. `PlaceWatcher` asks for Always access and restarts at every launch, background
  ones included. Visits catch every stop of six minutes or more; departures arrive 1–5 minutes late, arrivals 1–17.
  Region exits arrive about a minute after the visit's departure. `CLMonitor` was dropped (it reported an exit six
  hours late, and lost a fence); each phone removes its old fences once (`retireMonitor`), and the region code
  touches only regions named by a place's id (`ownRegions`): iOS lists others among them too.
- **Kid phone:** events go to App Group `Places/events.jsonl` (`PlaceEvent`: when it happened, when the app heard,
  coordinates for visits, which API) and upload as `PlaceEvent` records right away from the app and with the
  extension's uploads otherwise (ledger `Places/events-uploaded.jsonl`). `PlaceWatcher` fences the family's places
  (below), re-adding a fence moved or resized in Wife360. A fence just added reports only that the phone isn't there,
  which isn't journaled as leaving. `Places/diagnostics.txt` logs every start, plan, raw event and problem;
  `thyme-inspect` takes the copied `Places/` as a fourth argument.
- **Places from Wife360:** the family's places are Wife360's (the family's location app, same team): ScreenThyme reads
  them and never writes them; parents (Wife360's admins, the only members who can add or change one) edit them in
  Wife360 › Places. The app, never an extension, reads the `Place` records of every `group-<uuid>` zone in
  `iCloud.com.danfoygel.wife360` (the creator's private database, everyone else's shared one: the phone's iCloud
  account must be in the family's Wife360), ids and types first, then the Places in full (`Wife360PlaceFetch`). Each
  is one JSON payload in `encryptedValues["payload"]`; `Wife360Place` decodes the four fields used, and keeps the
  UUID in Wife360's `place-<uuid>` id as the place's id. Kids' phones fetch at launch, background refreshes and each
  visit or crossing wake, at most every half hour; parents' phones after each family sync, at most every minute (5 on
  polls, pushes and background refreshes). What came is kept in App Group `Places/wife360-places.json`
  (`AppGroup.familyPlaces`); a failed fetch keeps the last (any record that didn't come, but one removed since
  the list, or a Place that doesn't decode fails it), and until the first one works the places parents named in
  ScreenThyme before stand in. The app's App ID has Wife360's container, ticked by hand in the developer portal (the
  App Store Connect API key can't add one); the extensions don't.
- **A kid's phone without Wife360's places:** its heartbeat carries how many it has (`Heartbeat.wife360Places`) and
  its last fetch (`Heartbeat.wife360Fetch`, `Wife360FetchReport`: when, what came of it, and since when the phone has
  had none: no fetch has worked yet, or the last that did found none). While it watches places (`Heartbeat.location`
  set), a phone with none for more than a day is an urgent health issue on parents' phones (`HealthIssue.noWife360Places`,
  "No places from Wife360 since…: not in a Wife360 family"), notified once and cleared by a heartbeat with places. A
  day (`HealthEvaluator.wife360Grace`), as the phone fetches only when the app runs, at most every half hour: a phone
  off overnight or a passing iCloud failure shouldn't alert, and it keeps the places it had meanwhile. Builds from
  before `wife360Fetch` say nothing: their nil `wife360Places` can't be told from a phone that has none.
- **More places than fences:** iOS watches 20 regions per app, so with more than 19 places a kid's phone fences those
  its schedule's modes use, wherever it is, then the nearest by the distance to their fence, plus a re-plan circle
  around itself reaching the fence of the nearest place left out (200 m to 50 km): leaving it plans again around a
  location iOS has from the last 2 minutes, else a fresh fix (`FencePlan`, as Wife360 does). It also plans again at
  every arrival iOS reports, when the places or the schedule's change, and at launch, from a location less than an
  hour old, else a fix.
- **ScreenThyme's places from before:** parents once named places in ScreenThyme (one `FamilyPlaces.<fixed id>`
  record); it's kept but no longer fetched by kids or saved. Each of its places whose fence matches a Wife360 place
  (centres within the smaller of the two fences, so a big place around a small one isn't it, or the same name, case
  and spaces ignored, with its centre inside the new fence; the nearest centre winning; `PlaceAliases`) became that
  place, in its temporary changes too: a parent's
  phone moves a kid's schedule geofences to it once (saved without Face ID, as set-up is, with a change history
  entry), and shows old events at it. It waits for the kid's heartbeat to say its phone has Wife360's places
  (`Heartbeat.wife360Places`): a phone that can't read them would find none of the new ones. Until the move, a kid's
  phone with Wife360's places reads its schedule's old places as the new (`AppGroup.loadPolicy`, from the old places
  it kept). Places with no match were dropped: their events and geofences show a removed place.
- **Logic (`ThymeCore/Places`):** `PlaceStays.build` turns crossings and visits into non-overlapping stays (a fence
  wins over a visit; a visit inside a fence counts as that place; a visit outside a fence ends that fence's stay).
  `LocationDay` shares each timeline block's seconds out among a family place, other locations (a visit no place
  covers) or moving (outside every visit).
- **Parents' Places tab:** a map of visits over a range the parent picks (Day to All time). Visits no place covers are grouped into spots
  (`VisitClusters`: within the larger of their accuracies, 50 m at least, the most precise seeding spots). Tapping a
  place or a spot shows it (`PlaceDetail`: its circle, address and visits); places are added in Wife360. A failed
  Wife360 fetch shows under the places. In the Simulator, which has no iCloud, `-addTestPlaces` stands in Home and
  School (`SampleData.places`).
- **Use by location:** a kid's day's Where section (`LocationDayView`), an app's Where in its details (today or the
  last 7 days), and Raw location (the day's visits on a map, stays, and every event with coordinates, accuracy, the
  place it matched and how late it came).
- **Timeline by place:** a kid's day's Timeline colours the in-use strip and each block by where the phone was
  (`PlaceStays.segments` cuts them at stay boundaries): the day's five locations with the most use
  (`LocationDay.topPlaces`, other locations and while moving included) get fixed colours (`PlaceColors`), the rest grey.
- **Parents are told when it stops:** while places are watched, heartbeats carry Location; anything short of Always
  with Precise Location is `denied` and raises the usual permission alert. A phone not watching places reports nil.
- The replay tool's school day comes with visits (spots in a public park) for the Simulator and the screen map.

## 20. A kid's Mac (spike)

Apple's Screen Time works on Macs, but its API for other apps doesn't: the macOS 27.2 SDK marks `AuthorizationCenter`,
`DeviceActivityCenter`, `DeviceActivityMonitor`, `DeviceActivityData.activityData`, `FamilyActivityData` and
`ManagedSettingsStore` `macOS, unavailable` (and `macCatalyst, unavailable`), so an iPad build run on a Mac can't use
them either. The spike asks whether an ordinary Mac app can capture a kid's Mac well enough instead.

- **Target `ThymeMac`:** a menu bar app (`LSUIElement`), not sandboxed, built from `ThymeMac/`, `ThymeCore` and
  `Shared/Sync/CloudRecords.swift`. It uploads as a test kid named "Mac" (`isTest`, so no health alerts) to the family
  zone of the Mac's iCloud account, as single-phone test mode does (§7.1). A build signed to run locally has no iCloud
  entitlement and only tracks (`MacCloud.isEntitled`). It uses the phones' App ID, `com.danfoygel.screenthyme`, which is
  universal and already has the iCloud container: builds signed with the App Store Connect API key
  (`-authenticationKeyPath`, no Xcode account) fail "Authentication failed" when they'd have to create a new App ID,
  and the API can't attach an iCloud container to one. The Mac is registered as a development device.
- **Capture:** `NSWorkspace` names the front app on every switch (bundle ID and name, no permission); every 5 s the
  tracker checks whether someone's there (`Presence`): no input for 2 minutes (`CGEventSource`), the screen locked or
  asleep, or another user's session is away, unless a process holds the display awake (a video, by IOKit power
  assertions). Idle use ends 30 s after the last input, as a phone's screen would lock, and the open span is
  uploaded only up to that point (or the last time the display was held awake, once a video ends), so nothing
  uploaded is later cut back. It's also saved with each upload (open.json)
  and kept at the next launch if the app stopped without closing it. A browser's front tab comes
  from Apple Events (Safari's and Chrome's dictionaries; Edge, Brave, Arc and Vivaldi share Chrome's; Firefox has
  none), behind macOS's Automation prompt per browser, with a 2 s timeout so a hung browser can't stall polling.
- **Records (`ThymeCore/Mac`, `MacUsage`):** closed spans go to Application Support/ScreenThymeMac/Spans/<day>.jsonl;
  every minute the tracker uploads, as a kid's phone would, `UsageSample`s (spans cut at hours and at every fire, each
  reported at its own end, as a phone fetches at each wake, so every minute is placed even when uploaded late; ids
  from the item and start, so an open span's last sample grows in place), total `UsageFire`s (minute n when the nth minute of app use was
  reached, websites aside) and `TrackedItem`s (an app's category from its `LSApplicationCategoryType`, mapped to
  Apple's names). Parents' phones show the Mac with no changes: the reconstruction needs only fires and samples.
- **Not tried:** enforcement (closing a blocked app on launch, `NSRunningApplication.terminate`; websites need a
  Network Extension filter), keeping a kid from quitting it (a standard account and a root LaunchDaemon), launching at
  login (`SMAppService`), and one kid with a phone and a Mac (records carry no device; §6).

**Findings so far:**
- Reading the front app and the time since the last input needs no permission prompt at all.
- Chrome's front tab was readable at once, with no Automation prompt shown (an ad-hoc signed build).
- Uploads work from a parent's Mac: it found its own Family zone and saved the Kid, items, samples and fires. Spans
  recorded before it could upload went up with the first upload.
- A parent's phone fetches them with no changes: the Kids list shows the Mac in use ("Claude for 12 min") and today's
  total, and its timeline matches the spans. Samples cut only at hours and uploaded late were drawn as guesses ("sometime
  between"); cut at every fire, every block is placed. Parents' phones drop a deleted kid but never a sample, so
  changing how samples are cut retires the test kid and starts a new one (`MacCloud.samplesVersion`).
- Apps are named by the Mac (`TrackedItem.name`). Icons come from the App Store lookup, which finds Mac App Store apps
  (Xcode) but not others (Claude, Chrome, Terminal, System Settings), which get the blank icon. The kid's day says
  "Phone in use".
- Websites: Chrome's front tab gives each site its own spans and items, as Apple's data does a phone's. Parents' phones
  name a browser's blocks by their website only for `BuiltInApps.browsers`, which held only iOS bundle IDs; the Mac's
  browsers are in it now.
- Idle: with nobody at the Mac, it went away 2 minutes after the last input and the use ended 30 s after it (within a
  poll), with nothing uploaded past that. On battery this Mac's display sleeps and the screen locks at the same 2
  minutes, so the lock was seen too (locked: away, even once the display is woken).
- A video playing in Chrome holds the display awake through Chrome's own process (`NoDisplaySleepAssertion` "Video
  Wake Lock") while its tab is visible, even with Chrome behind another app, which then keeps that app's use going while
  nobody types. A video in a background tab, or behind a sleeping display, holds it on and off for seconds at a time,
  so the tracker counts it only once every poll for 10 s has seen it. One such hold lasted 20 s, so a background
  tab's video may still add short stretches: untested.
- A video in a visible tab with nobody at the Mac: the display stayed on and each minute counted for 8 minutes (YouTube
  autoplayed the next video). Started from idle, it counts from about 15 s in (the 10 s above, then a poll); paused,
  the Mac was away 3 s later and the use ended at the last poll that saw the lock, 2 s before the pause.
- The Dock holds its own display-awake assertion ("Turn off display sleep due to Exposé hot corner") while the pointer
  rests in a hot corner, for as long as it stays there: it kept a Mac nobody was at in use. macOS's own processes
  (Dock, loginwindow, WindowManager) don't count now. Quitting or sleeping while idle closed the use when it happened,
  adding the idle minutes; it now ends where idle would end it.

**To verify:** websites on a parent's phone with a build that has the Mac's browsers; a video in a background tab;
Safari (the Automation prompt, and which process holds its video's assertion); sleep and fast user switching.
