import Foundation

extension Inspection {
    /// enforcement.json: the plan the kid's `Enforcer` last applied. The app's `AppliedPlan`
    /// (Shared/Storage/AppliedPlan.swift), which lives outside ThymeCore.
    public struct AppliedPlan: Codable, Sendable {
        public var plan: EnforcementPlan
        public var at: Date
        public var limitNames: [UUID: String]
        public var unshielded: Set<UUID>?

        public init(plan: EnforcementPlan, at: Date, limitNames: [UUID: String] = [:], unshielded: Set<UUID>? = nil) {
            self.plan = plan
            self.at = at
            self.limitNames = limitNames
            self.unshielded = unshielded
        }
    }

    /// sampler-snapshot.json: Apple's per-hour totals at the Sampler's last fetch, which the kid's `Enforcer` counts
    /// today's use from. The app's `UsageSnapshot` (Shared/ScreenTime/UsageSnapshot.swift).
    public struct UsageHours: Codable, Sendable {
        public var day: DayKey
        public var at: Date
        public var hours: HourlyTotals.Hours

        public init(day: DayKey, at: Date, hours: HourlyTotals.Hours) {
            self.day = day
            self.at = at
            self.hours = hours
        }

        /// Seconds per app and website item, as `UsageSnapshot.todayUsage` counts them: an item with a match uses
        /// what its match uses.
        public func usage(kidID: UUID, items: [UUID: TrackedItem]) -> [UUID: Double] {
            var usage: [UUID: Double] = [:]
            for (_, keys) in hours {
                for (key, seconds) in keys {
                    let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
                    guard parts.count == 2 else { continue }
                    let kind: ItemKind = parts[0] == "web" ? .domain : .app
                    usage[TrackedItem.id(kid: kidID, kind: kind, identifier: parts[1]), default: 0] += seconds
                }
            }
            for item in items.values {
                if let match = item.match, let seconds = usage[match] { usage[item.id] = seconds }
            }
            return usage
        }
    }

    /// What `thyme-inspect limits` shows for each of a kid's limits, from the files `Tools/phones.sh pull <kid> group`
    /// copies: the limit's items, budget and grants, its use worked out by `EnforcementPlanner` itself over Apple's
    /// totals (what the phone enforces) and over the day's samples, whether it's used up (recomputed, and in the plan
    /// last applied), what passes it and why, and when it was reached.
    public struct LimitReport: Sendable {
        /// The files of a kid phone's App Group (Library/ScreenThyme) the report reads.
        public struct Files: Sendable {
            public var policy: Policy
            public var items: [TrackedItem]
            /// enforcement-state.json
            public var state: EnforcementDayState?
            /// enforcement.json
            public var applied: AppliedPlan?
            /// sampler-snapshot.json
            public var snapshot: UsageHours?
            /// Outbox/Samples/samples-<day>.jsonl, every day there is
            public var samples: [DayKey: [UsageSample]]
            /// grants.jsonl and Outbox/self-grants.jsonl: every answer the phone applied
            public var grants: [TimeGrant]
            /// Outbox/limits-reached.jsonl
            public var reached: [LimitReached]
            /// Outbox/limit-goal-days.jsonl
            public var goalDays: [LimitGoalDay]
            /// web-mirror.json, and inventory.json's last apps import
            public var webMirror: WebMirror?
            public var lastAppsImport: Date?

            public init(policy: Policy, items: [TrackedItem], state: EnforcementDayState? = nil,
                        applied: AppliedPlan? = nil, snapshot: UsageHours? = nil, samples: [DayKey: [UsageSample]] = [:],
                        grants: [TimeGrant] = [], reached: [LimitReached] = [], goalDays: [LimitGoalDay] = [],
                        webMirror: WebMirror? = nil,
                        lastAppsImport: Date? = nil) {
                self.policy = policy
                self.items = items
                self.state = state
                self.applied = applied
                self.snapshot = snapshot
                self.samples = samples
                self.grants = grants
                self.reached = reached
                self.goalDays = goalDays
                self.webMirror = webMirror
                self.lastAppsImport = lastAppsImport
            }

            public struct Missing: Error, CustomStringConvertible {
                public var description: String
            }

            /// Reads a pulled App Group directory. Only policy.json and items.json are required.
            public static func load(group: URL) throws -> Files {
                func data(_ path: String) -> Data? { try? Data(contentsOf: group.appending(path: path)) }
                func decode<T: Decodable>(_ type: T.Type, _ path: String) throws -> T? {
                    guard let data = data(path) else { return nil }
                    do { return try JSONDecoder.thyme.decode(type, from: data) } catch {
                        throw Missing(description: "\(path) doesn't decode with this build's types: \(error)")
                    }
                }
                guard let policy = try decode(Policy.self, "policy.json") else {
                    throw Missing(description: "no policy.json in \(group.path): pull a kid phone's group")
                }
                let items = try decode([TrackedItem].self, "items.json") ?? []
                var samples: [DayKey: [UsageSample]] = [:]
                let directory = group.appending(path: "Outbox/Samples")
                let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
                for name in names where name.hasPrefix("samples-") && name.hasSuffix(".jsonl") {
                    let text = name.dropFirst("samples-".count).dropLast(".jsonl".count)
                    guard let day = DayKey(string: String(text)) else { continue }
                    samples[day] = JSONLinesFile<UsageSample>(url: directory.appending(path: name)).readAll()
                }
                struct Inventory: Decodable { var appsAt: Date? }
                return Files(
                    policy: policy, items: items,
                    state: try decode(EnforcementDayState.self, "enforcement-state.json"),
                    applied: try decode(AppliedPlan.self, "enforcement.json"),
                    snapshot: try? decode(UsageHours.self, "sampler-snapshot.json"),
                    samples: samples,
                    grants: JSONLinesFile<TimeGrant>(url: group.appending(path: "grants.jsonl")).readAll()
                        + JSONLinesFile<TimeGrant>(url: group.appending(path: "Outbox/self-grants.jsonl")).readAll(),
                    reached: JSONLinesFile<LimitReached>(url: group.appending(path: "Outbox/limits-reached.jsonl")).readAll(),
                    goalDays: JSONLinesFile<LimitGoalDay>(url: group.appending(path: "Outbox/limit-goal-days.jsonl")).readAll(),
                    webMirror: try? decode(WebMirror.self, "web-mirror.json"),
                    lastAppsImport: (try? decode(Inventory.self, "inventory.json"))?.appsAt)
            }

            /// The latest day the phone's enforcement files speak for.
            public func latestDay(calendar: Calendar = .current) -> DayKey? {
                [state?.day, applied.map { DayKey($0.at, calendar: calendar) }, snapshot?.day, samples.keys.max()]
                    .compactMap { $0 }.max()
            }
        }

        /// Never shielded and left out of all-apps limits: ScreenThyme, Phone and the call screen. A copy of
        /// `Enforcer.exemptBundleIDs` (Shared/ScreenTime/Enforcer.swift): change both together.
        public static let exemptBundleIDs: Set<String> = ["com.danfoygel.screenthyme", BuiltInApps.phone,
                                                          BuiltInApps.callScreen]

        /// The report, a line each. `limit`: a limit's name (any case) or id prefix, else every limit. `day`: the
        /// latest the files speak for unless given; an earlier day has only its samples (the state, plan and Apple's
        /// totals are the latest day's). `now`: the time the report counts at; the later of the plan last applied and
        /// Apple's last fetch on that day, unless given.
        public static func lines(_ files: Files, limit wanted: String? = nil, day: DayKey? = nil, now: Date? = nil,
                                 calendar: Calendar = .current) throws -> [String] {
            let apple = Dictionary(files.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let day = day ?? files.latestDay(calendar: calendar) ?? DayKey(Date(), calendar: calendar)
            let state = files.state?.day == day ? files.state : nil
            let applied = files.applied.flatMap { DayKey($0.at, calendar: calendar) == day ? $0 : nil }
            let snapshot = files.snapshot?.day == day ? files.snapshot : nil
            let now = now ?? [applied?.at, snapshot?.at].compactMap { $0 }.max()
                ?? min(Date(), day.end(in: calendar).addingTimeInterval(-1))
            func clock(_ date: Date) -> String {
                var style = Date.FormatStyle(date: .omitted, time: .shortened)
                style.timeZone = calendar.timeZone
                return date.formatted(style)
            }
            func minutes(_ seconds: Double) -> String { "\(Int(seconds / 60)) min" }

            let stored = files.policy.current(at: now, calendar: calendar).resolved(items: apple)
            // As enforced: limits with a goal, adapted by the days judged before this one.
            let policy = stored.adapted { files.goalDays.reduction(for: $0, on: day) }
            let items = CustomCategories(policy: policy, items: apple).categorizing(apple)
            func name(_ id: UUID) -> String {
                guard let item = items[id] else { return String(id.uuidString.prefix(8)) }
                return item.kind == .category ? "\(item.displayName) (category)" : item.displayName
            }
            let samples = UsageSample.latestPerStart(files.samples[day] ?? [])
            let fromSamples = AppDetails.usage(samples, items: apple)
            let fromApple = snapshot?.usage(kidID: files.policy.kidID, items: apple)
            // What the Enforcer counts: Apple's totals. On the latest day without them (none fetched yet that day, or
            // the file unreadable), nothing, as `UsageSnapshot.todayUsage` does. Only an earlier day, which the phone
            // no longer enforces, is counted from its samples.
            let isLatest = day == files.latestDay(calendar: calendar)
            let usage = fromApple ?? (isLatest ? [:] : fromSamples)
            let neverBlocked = Set(apple.values.filter { $0.kind == .app && exemptBundleIDs.contains($0.identifier) }.map(\.id))
            let webMirrored = files.webMirror?.mirrored(items: apple, today: day, lastImport: files.lastAppsImport) ?? []
            let exempt = neverBlocked.union(webMirrored)
            let plan = EnforcementPlanner.plan(policy: policy, items: apple, usage: usage,
                                               state: state ?? EnforcementDayState(day: day), now: now, exempt: exempt,
                                               calendar: calendar)
            let weekday = calendar.component(.weekday, from: now)
            let dayGrants = Dictionary(
                (files.grants + (state?.grants.map(\.grant) ?? [])).filter { DayKey($0.at, calendar: calendar) == day }
                    .map { ($0.requestID, $0) }, uniquingKeysWith: { TimeGrant.latest($0, $1) }).values
            let appliedGrants = Dictionary((state?.grants ?? []).map { ($0.grant.requestID, $0) },
                                           uniquingKeysWith: { _, b in b })

            var limits = policy.limits
            if let wanted = wanted?.lowercased() {
                limits = limits.filter { $0.name.lowercased() == wanted || $0.id.uuidString.lowercased().hasPrefix(wanted) }
                guard !limits.isEmpty else {
                    throw Files.Missing(description: "no limit \(wanted) (have: \(policy.limits.map(\.name).joined(separator: ", ")))")
                }
            }

            var out: [String] = []
            var header = "Limits on \(day), as of \(clock(now))"
            var sources: [String] = []
            if let applied { sources.append("plan applied \(clock(applied.at))") }
            if let snapshot { sources.append("Apple's totals fetched \(clock(snapshot.at))") }
            let refetches = (files.samples[day]?.count ?? 0) - samples.count
            sources.append("\(samples.count) samples" + (refetches > 0 ? " (\(refetches) refetched left out)" : ""))
            if state == nil { sources.append("no enforcement state for this day") }
            header += " (" + sources.joined(separator: "; ") + ")"
            out.append(header)
            out.append("Policy \(policy.enabled ? "enforced" : "OFF: nothing is enforced")"
                + (policy.alwaysAllowed.isEmpty ? "" : " · Always Allowed: " + policy.alwaysAllowed.map(name).sorted().joined(separator: ", ")))
            if policy.limits.isEmpty { out.append("No limits.") }

            for limit in limits {
                out.append("")
                let today = limit.minutes(on: weekday)
                let what = limit.allApps ? "all apps" : limit.items.map(name).sorted().joined(separator: ", ")
                out.append("\(limit.name)\(limit.enabled ? "" : " (off)") · \(today) min today · counts \(what) · \(limit.id.uuidString.prefix(8))")
                if let goal = limit.goal, let own = stored.limits.first(where: { $0.id == limit.id }) {
                    var line = "  Goal: \(goal.minutes) min, −\(goal.failDecrement) when missed, +\(goal.successIncrement) when met"
                    line += " · parents' limit \(own.minutes(on: weekday)) min"
                    if let last = files.goalDays.history(of: limit.id).first(where: { $0.day < day }) {
                        line += " · \(last.day) \(last.isMet ? "met" : "missed") at \(last.usedMinutes) min"
                    }
                    out.append(line)
                }
                guard limit.enabled else { continue }

                // Use, by the planner's own count.
                let counted = EnforcementPlanner.usedSeconds(limit, items: items, usage: usage,
                                                             alwaysAllowed: policy.alwaysAllowed, exempt: exempt)
                var used = "  Used: \(minutes(counted)) (\(Int(counted)) s)"
                let bySamples = EnforcementPlanner.usedSeconds(limit, items: items, usage: fromSamples,
                                                               alwaysAllowed: policy.alwaysAllowed, exempt: exempt)
                if fromApple != nil {
                    used += " by Apple's totals, what the phone enforces · \(minutes(bySamples)) (\(Int(bySamples)) s) from samples"
                } else if isLatest {
                    used += ": the phone counts nothing, with no Apple's totals for this day (sampler-snapshot.json"
                        + " missing, unreadable or from another day) · \(minutes(bySamples)) (\(Int(bySamples)) s) from samples"
                } else {
                    used += " from samples (no Apple's totals for this day)"
                }
                out.append(used)
                let shownUsage = usage.isEmpty ? fromSamples : usage
                let perItem = shownUsage.keys.compactMap { id -> (UUID, Double)? in
                    let seconds = EnforcementPlanner.usedSeconds(limit, items: items, usage: [id: shownUsage[id] ?? 0],
                                                                 alwaysAllowed: policy.alwaysAllowed, exempt: exempt)
                    return seconds >= 1 ? (id, seconds) : nil
                }.sorted { $0.1 > $1.1 }
                if !perItem.isEmpty {
                    let shown = perItem.prefix(12).map { "\(name($0.0)) \(Int($0.1)) s" }
                    out.append("    " + shown.joined(separator: " · ")
                        + (perItem.count > 12 ? " · and \(perItem.count - 12) more" : ""))
                }

                // Budget and grants.
                let grants = dayGrants.filter { $0.reason == .limit(limit.id) }.sorted { $0.at < $1.at }
                let budget = EnforcementPlanner.budget(for: limit.id, minutes: today,
                                                       grants: (state?.grants ?? []).filter(\.grant.approved))
                var budgetLine = "  Budget: " + (budget.map { "\($0) min" } ?? "none: the rest of the day was given")
                if let extra = EnforcementPlanner.extraMinutes(for: limit.id, grants: grants) {
                    if extra > 0 {
                        budgetLine += " · grants add \(extra) min"
                        if let own = EnforcementPlanner.selfApprovedMinutes(for: limit.id, grants: grants), own > 0 {
                            budgetLine += " (\(own) self-approved)"
                        }
                    }
                } else {
                    budgetLine += " · a grant gave the rest of the day"
                }
                out.append(budgetLine)
                for grant in grants {
                    var line = "    \(clock(grant.at)) "
                    line += grant.isSelfApproved ? "self-approved" : grant.approved ? "approved by \(grant.by)" : "declined by \(grant.by)"
                    if grant.approved {
                        line += ": " + (grant.minutes.map { "\($0) min" } ?? "rest of day")
                        line += grant.itemID.map { " for \(name($0))" } ?? ", raises the limit"
                    } else {
                        line += grant.itemID.map { ": \(name($0))" } ?? ": the limit"
                    }
                    if let change = grant.changed { line += " (changed by \(change.by) at \(clock(change.at)), first \(change.from.map { "\($0) min" } ?? "rest of day"))" }
                    if let ended = grant.endedAt { line += " · ended \(clock(ended)) by \(grant.endedBy ?? "a parent")" }
                    if let applied = appliedGrants[grant.requestID] {
                        line += " · applied \(clock(applied.appliedAt)) at \(Int(applied.baselineSeconds)) s used"
                        if grant.approved, applied.grant.itemID != nil {
                            line += EnforcementPlanner.isLeft(applied, usage: usage, now: now, items: items) ? ", time left" : ", used up"
                        }
                    } else if grant.approved {
                        line += " · not in today's enforcement state"
                    }
                    out.append(line)
                }
                let minutesTaken = (state?.extraMinutes ?? []).filter { $0.reason == .limit(limit.id) }
                for minute in minutesTaken {
                    out.append("    one more minute \(clock(minute.at))–\(clock(minute.until))"
                        + (minute.itemID.map { " for \(name($0))" } ?? " for every app it counts")
                        + (minute.isActive(at: now) ? " (running)" : ""))
                }

                // iOS's own threshold event.
                if !limit.allApps {
                    let miscounts = EnforcementPlanner.eventMiscounts(limit, policy: policy, items: apple)
                    var event = "  iOS's event: "
                    event += state?.limitFires[limit.id].map { "fired at \($0) min" } ?? "hasn't fired"
                    if miscounts { event += " · ignored: it would count what the limit doesn't, so only our own count ends it" }
                    out.append(event)
                }

                // Used up, recomputed and as applied.
                var exhausted = "  Exhausted: "
                exhausted += plan.exhaustedLimits.contains(limit.id) ? "yes" : "no"
                exhausted += " (recomputed: \(plan.used[limit.id].map(String.init) ?? "?") of \(plan.budgets[limit.id].map { "\($0)" } ?? "unlimited") min)"
                if let applied {
                    let applied = applied.plan
                    exhausted += " · plan applied: " + (applied.exhaustedLimits.contains(limit.id) ? "yes" : "no")
                        + " (\(applied.used[limit.id].map(String.init) ?? "?") of \(applied.budgets[limit.id].map { "\($0)" } ?? "unlimited") min)"
                }
                out.append(exhausted)

                // What passes it, and why.
                var passes: [String] = []
                let allowed = policy.alwaysAllowed.filter { id in
                    limit.allApps || EnforcementPlanner.counts(limit, item: id, items: items, alwaysAllowed: [])
                }
                passes += allowed.map { "\(name($0)) (Always Allowed)" }.sorted()
                if limit.allApps {
                    passes += neverBlocked.map { "\(name($0)) (never blocked)" }.sorted()
                    passes += webMirrored.subtracting(neverBlocked).map { "\(name($0)) (its use is its website's)" }.sorted()
                }
                let granted = plan.limitPasses[limit.id] ?? []
                passes += granted.map { "\(name($0)) (granted, time left)" }.sorted()
                if let applied, let shown = applied.plan.limitPasses[limit.id]?.subtracting(granted), !shown.isEmpty {
                    passes += shown.map { "\(name($0)) (granted in the plan applied)" }.sorted()
                }
                passes += minutesTaken.filter { $0.isActive(at: now) }
                    .map { minute in minute.itemID.map { "\(name($0)) (one more minute)" } ?? "everything (one more minute)" }
                out.append("  Passes: " + (passes.isEmpty ? "nothing" : passes.joined(separator: " · ")))

                // When it ran out.
                let reached = files.reached.filter { $0.limitID == limit.id && DayKey($0.at, calendar: calendar) == day }
                    .sorted { $0.at < $1.at }
                out.append("  Reached: " + (reached.isEmpty ? "not today"
                    : reached.map { "\(clock($0.at)) at \($0.minutes) min" }.joined(separator: " · ")))
            }
            return out
        }
    }

    /// What `thyme-inspect samples` shows: each sample of the matching items, a line each, in start order, with a
    /// running total per item. Samples that share a start are marked: the later fetch's copy holding a lost fetch's
    /// seconds again is left out of every reader's count (`UsageSample.latestPerStart`), and so of the total here.
    /// `matching`: text in an item's name or identifier, or an id prefix; every item when nil.
    public static func sampleLines(_ samples: [UsageSample], items: [UUID: TrackedItem], matching text: String? = nil,
                                   calendar: Calendar = .current) -> [String] {
        let text = text?.lowercased()
        func matches(_ id: UUID) -> Bool {
            guard let text else { return true }
            if id.uuidString.lowercased().hasPrefix(text) { return true }
            guard let item = items[id] else { return false }
            return item.displayName.lowercased().contains(text) || item.identifier.lowercased().contains(text)
        }
        func clock(_ date: Date) -> String {
            var style = Date.FormatStyle(date: .omitted, time: .standard)
            style.timeZone = calendar.timeZone
            return date.formatted(style)
        }
        let kept = Set(UsageSample.latestPerStart(samples).map(\.id))
        var out: [String] = []
        let byItem = Dictionary(grouping: samples.filter { matches($0.itemID) }, by: \.itemID)
        let order = byItem.keys.sorted {
            (items[$0]?.displayName.lowercased() ?? $0.uuidString) < (items[$1]?.displayName.lowercased() ?? $1.uuidString)
        }
        for id in order {
            let list = byItem[id, default: []].sorted { ($0.start, $0.reportedAt ?? $0.end) < ($1.start, $1.reportedAt ?? $1.end) }
            let starts = Dictionary(grouping: list, by: \.start).mapValues(\.count)
            let total = list.filter { kept.contains($0.id) }.reduce(0) { $0 + $1.seconds }
            let raw = list.reduce(0) { $0 + $1.seconds }
            let item = items[id]
            out.append("\(item?.displayName ?? String(id.uuidString.prefix(8)))"
                + (item.map { " (\($0.identifier))" } ?? "")
                + " · samples: \(list.count) · \(Int(total)) s (\(Int(total / 60)) min)"
                + (raw != total ? ", \(Int(raw)) s with the dropped ones" : ""))
            var running = 0.0
            for sample in list {
                let isKept = kept.contains(sample.id)
                if isKept { running += sample.seconds }
                let hour = calendar.component(.hour, from: sample.start)
                var line = "  \(clock(sample.start))–\(clock(sample.end))  hour \(String(format: "%02d", hour))"
                line += "  \(String(format: "%6.0f", sample.seconds)) s  total \(Int(running)) s"
                if let reported = sample.reportedAt { line += "  reported \(clock(reported))" }
                if let count = starts[sample.start], count > 1 {
                    line += isKept ? "  ⚠ same start ×\(count), kept" : "  ⚠ same start ×\(count), dropped (refetch)"
                }
                out.append(line)
            }
        }
        return out
    }
}
