import Foundation
import ManagedSettings
import ThymeCore

/// What the block page and its buttons know (PLAN.md §15.2), read from the App Group: the applied plan, the policy,
/// the kid's items and today's requests. Compiled into both shield extensions.
struct ShieldContext {
    let config = SharedConfig.load()
    let applied = AppGroup.load(AppliedPlan.self, from: AppGroup.enforcementURL)
    /// Groups resolved to their items, following new tokens (`Policy.resolved(items:)`).
    let policy: Policy?
    let items: [TrackedItem]
    let state = AppGroup.load(EnforcementDayState.self, from: AppGroup.enforcementStateURL)

    init() {
        let items = AppGroup.loadNamedItems()
        self.items = items
        policy = AppGroup.loadPolicy()?.resolved(items: Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
    }

    /// A blocked app, website or category as the shield names it: a parent's name for it first (`AppNames`, as the
    /// item's nickname), then Apple's.
    struct Target {
        var item: TrackedItem?
        var category: TrackedItem?
        var name: String
    }

    func target(app: Application, category: ActivityCategory? = nil) -> Target {
        let item = items.first { candidate in
            guard candidate.kind == .app else { return false }
            // Scanned items have only a token; Apple's data items only a bundle ID.
            if let token = app.token, TokenCoding.application(candidate.tokenData) == token { return true }
            return app.bundleIdentifier.map { candidate.identifier == $0 } ?? false
        }
        return Target(item: item, category: categoryItem(category, name: item?.category),
                      name: item?.nickname ?? app.localizedDisplayName ?? item?.displayName ?? "This app")
    }

    func target(domain: WebDomain, category: ActivityCategory? = nil) -> Target {
        let item = items.first { candidate in
            guard candidate.kind == .domain else { return false }
            if let token = domain.token, TokenCoding.webDomain(candidate.tokenData) == token { return true }
            return domain.domain.map { candidate.identifier == $0 } ?? false
        }
        return Target(item: item, category: categoryItem(category, name: item?.category),
                      name: item?.nickname ?? domain.domain ?? item?.displayName ?? "This website")
    }

    func target(appToken: ApplicationToken) -> Target {
        target(app: Application(token: appToken))
    }

    /// A press on a category shield (Downtime, category limits) names only the category.
    func target(categoryToken: ActivityCategoryToken) -> Target {
        let category = items.first { $0.kind == .category && TokenCoding.category($0.tokenData) == categoryToken }
        return Target(item: nil, category: category, name: category.map(name(of:)) ?? "These apps")
    }

    /// A scanned category goes by its match's name, from Apple's data (`TokenMatching`).
    func name(of category: TrackedItem) -> String {
        if category.nickname == nil, let match = category.match, let named = items.first(where: { $0.id == match }) {
            return named.displayName
        }
        return category.displayName
    }

    func target(domainToken: WebDomainToken) -> Target {
        target(domain: WebDomain(token: domainToken))
    }

    /// What a button press on this page will name: a page shown through a category shield passes the category to the
    /// action extension, not the app.
    func pressed(_ target: Target, inCategory: Bool) -> Target {
        guard inCategory else { return target }
        return Target(item: nil, category: target.category, name: target.category.map(name(of:)) ?? "These apps")
    }

    private func categoryItem(_ category: ActivityCategory?, name: String?) -> TrackedItem? {
        items.first { candidate in
            guard candidate.kind == .category else { return false }
            if let token = category?.token, TokenCoding.category(candidate.tokenData) == token { return true }
            return candidate.identifier == (category?.localizedDisplayName ?? name)
        }
    }

    /// Why `target` is blocked, by the plan: Downtime first, then limits, then always blocked, then a category the
    /// policy in effect prohibits, then a break (the one that lasts longest first).
    func reason(for target: Target) -> BlockReason? {
        guard let plan = applied?.plan else { return nil }
        let ids = Set([target.item?.id, target.category?.id].compactMap { $0 })
        if let downtime = plan.downtime, ids.isDisjoint(with: plan.downtimeExceptions) { return .downtime(downtime.windowID) }
        for downtime in plan.scopedDowntime where !downtime.items.isDisjoint(with: ids) && downtime.exceptions.isDisjoint(with: ids) {
            return .downtime(downtime.windowID)
        }
        // A limit on the app itself first, then all-apps limits.
        let exhausted = (policy?.limits ?? []).filter { plan.exhaustedLimits.contains($0.id) }
            .sorted { ($0.allApps ? 1 : 0, $0.id.uuidString) < ($1.allApps ? 1 : 0, $1.id.uuidString) }
        for limit in exhausted where (limit.allApps ? plan.allAppsLimited : !limit.items.isDisjoint(with: ids))
            && (plan.limitPasses[limit.id] ?? []).isDisjoint(with: ids) {
            return .limit(limit.id)
        }
        if !plan.blockedItems.isDisjoint(with: ids) { return .blocked }
        if let prohibited = plan.prohibited,
           !prohibited.items.isDisjoint(with: ids) && prohibited.exceptions.isDisjoint(with: ids) {
            return .prohibited(prohibited.policyID)
        }
        if plan.breakTime != nil, ids.isDisjoint(with: plan.breakExceptions) { return .breakTime }
        // Shielded but unexplained (the plan changed since): most likely Downtime or a limit just ended.
        return plan.exhaustedLimits.first.map { .limit($0) }
    }

    func title(for reason: BlockReason?) -> String {
        switch reason {
        case .downtime: "Downtime"
        case .limit: "Time limit"
        case .blocked, .prohibited: "Not allowed"
        case .breakTime: "Break time"
        case .alwaysAllow, nil: "Blocked"
        }
    }

    func subtitle(for target: Target, reason: BlockReason?) -> String {
        if let request = pendingRequest(for: target) {
            return "You asked for \(Self.describe(minutes: request.minutes)). Tap Ask for more time to see the answer."
        }
        if let answer = lastAnswer(for: target), !answer.approved {
            return "Your parent said no to more time for \(target.name) today."
        }
        switch reason {
        case let .downtime(windowID):
            guard let downtime = applied?.plan.downtime(windowID) else { return "\(target.name) is off during Downtime." }
            return "\(target.name) is off until \(downtime.interval.end.formatted(date: .omitted, time: .shortened))."
        case let .limit(limitID):
            let name = applied?.limitNames[limitID] ?? target.name
            if applied?.plan.budgets[limitID] == 0 { return "\(name) is off today." }
            let budget = applied?.plan.budgets[limitID].map { " (\(Self.describe(minutes: $0)))" } ?? ""
            return "You've reached today's limit for \(name)\(budget)."
        case .blocked:
            return "Your parents don't allow \(target.name)."
        case .prohibited:
            guard let prohibited = applied?.plan.prohibited else { return "\(target.name) isn't allowed now." }
            let when = prohibited.mode == Schedule.defaultModeName ? "now" : "during \(prohibited.mode)"
            let until = prohibited.until.map { ", until \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
            return "\(target.name) isn't allowed \(when)\(until)."
        case .breakTime:
            guard let breakTime = applied?.plan.breakTime else { return "Time for a break." }
            return "Time for a break, until \(breakTime.end.formatted(date: .omitted, time: .shortened))."
        case .alwaysAllow, nil:
            return "\(target.name) is blocked by ScreenThyme."
        }
    }

    // MARK: - More time

    /// "Ask for more time" opens this menu (iOS 26.4 submenu items), or with no choice to make asks straight away.
    enum MoreTime {
        case oneMoreMinute
        case ask

        /// `minutes`: the kid phone's choice for one more minute (`SharedConfig.extraMinuteLength`).
        func title(minutes: Int) -> String {
            switch self {
            case .oneMoreMinute: minutes == 1 ? "One more minute" : "\(minutes) more minutes"
            case .ask: "Ask a parent"
            }
        }
    }

    /// The menu for a press on `target` (see `pressed`). The page and the action extension compute it alike, so the
    /// item pressed maps back to the same choice.
    func moreTimeMenu(for target: Target) -> [MoreTime] {
        extraMinuteScope(for: target) == nil ? [] : [.oneMoreMinute, .ask]
    }

    /// What one more minute would let through: as a request would ask (`requestScope`), if today's minute for it is
    /// unused. Never for apps that aren't allowed.
    func extraMinuteScope(for target: Target) -> (itemID: UUID?, reason: BlockReason)? {
        guard let scope = requestScope(for: target) else { return nil }
        let now = Date()
        let today = EnforcementDayState.current(state, day: DayKey(now))
        let windowStart = policy?.downtimeStart(scope.reason, at: now)
        return today.canTakeExtraMinute(itemID: scope.itemID, reason: scope.reason, windowStart: windowStart) ? scope : nil
    }

    /// Why the block page offers no one more minute for `target`, for the request page; nil when it is offered (or
    /// there's nothing blocking `target`).
    func noExtraMinuteReason(for target: Target) -> String? {
        guard let blockReason = reason(for: target), extraMinuteScope(for: target) == nil else { return nil }
        let minute = MoreTime.oneMoreMinute.title(minutes: config.extraMinuteLength).lowercased()
        switch blockReason {
        case .blocked, .prohibited:
            return "Blocked apps don't get \(minute). Ask your parents below."
        case .downtime, .limit, .breakTime:
            // One a day per app, whichever rule it was for; with no app, one per Downtime, limit or break.
            if requestScope(for: target)?.itemID != nil { return "You've already used \(minute) for \(target.name) today." }
            let rule = switch blockReason {
            case .downtime: "this Downtime"
            case .limit: "this limit"
            default: "this break"
            }
            return "You've already used \(minute) for \(rule)."
        case .alwaysAllow: return nil
        }
    }

    // MARK: - Requests

    /// What a request for `target` asks for: Downtime off for that app (or the whole phone, with no app), more time on
    /// a limit, or an exception for a blocked app or category. Nil: nothing to ask for. An all-apps limit's shield
    /// names only a category, which says nothing: like Downtime, its press is for the whole phone. Downtime for some
    /// apps shields their categories by name, so its press is for the category.
    func requestScope(for target: Target) -> (itemID: UUID?, reason: BlockReason)? {
        switch reason(for: target) {
        case let .downtime(id)? where applied?.plan.downtime?.windowID != id: (target.item?.id ?? target.category?.id, .downtime(id))
        case let .downtime(id)?: (target.item?.id, .downtime(id))
        case let .limit(id)? where policy?.limits.first(where: { $0.id == id })?.allApps == true: (target.item?.id, .limit(id))
        case let .limit(id)?: (target.item?.id ?? target.category?.id, .limit(id))
        case .blocked?: (target.item?.id ?? target.category?.id).map { ($0, .blocked) }
        // Its shields name the category, so a press is for the app if known, else the category.
        case let .prohibited(id)?: (target.item?.id ?? target.category?.id).map { ($0, .prohibited(id)) }
        // Like whole-phone Downtime: the shield names only a category, so a press without an app is for the whole phone.
        case .breakTime?: (target.item?.id, .breakTime)
        case .alwaysAllow?, nil: nil
        }
    }

    /// Today's unanswered request this page's request would repeat.
    func pendingRequest(for target: Target) -> TimeRequest? {
        guard let scope = requestScope(for: target) else { return nil }
        let answered = Set(state?.grants.map(\.grant.requestID) ?? [])
        let today = DayKey(Date())
        return AppGroup.requests.readAll().last { request in
            DayKey(request.at) == today && !answered.contains(request.id) && request.reason == scope.reason
                && (scope.itemID == nil || request.itemID == scope.itemID)
        }
    }

    func lastAnswer(for target: Target) -> TimeGrant? {
        guard let scope = requestScope(for: target) else { return nil }
        return state?.grants.last { $0.grant.reason == scope.reason && $0.grant.itemID == scope.itemID }?.grant
    }

    /// Queues a request for more time and an alert for the parents, for the app to upload. `name` is what the request
    /// names (the app, or the category), so parents see what the time is for.
    func request(_ target: Target, name: String?, minutes: Int?, note: String? = nil) -> TimeRequest? {
        guard let kid = config.kid, let scope = requestScope(for: target) else { return nil }
        let request = TimeRequest(kidID: kid.id, itemID: scope.itemID, reason: scope.reason, minutes: minutes, at: Date(),
                                  note: note)
        var body = describe(request, name: name)
        if let note { body += " \u{201C}\(note)\u{201D}" }
        let alert = AlertRecord(kidID: kid.id, ruleID: nil, itemID: scope.itemID, at: request.at,
                                title: "\(kid.displayName) asks for more time", body: body)
        do {
            try AppGroup.requests.append(contentsOf: [request])
            try AppGroup.outbox.append(contentsOf: [alert])
            try? AppGroup.journal.append(.note("asked for more time: \(body)"))
        } catch {
            try? AppGroup.journal.append(.note("request failed: \(error)"))
        }
        return request
    }

    /// What a request asks for, for the parents' alert: "30 more minutes for YouTube during Downtime."
    func describe(_ request: TimeRequest, name: String?) -> String {
        let amount = Self.describe(minutes: request.minutes).capitalizedFirst
        let what = name ?? (items.first { $0.id == request.itemID }?.kind == .category ? "this category" : "this app")
        return switch request.reason {
        case .downtime: request.itemID == nil ? "\(amount) of Downtime off, for the whole phone." : "\(amount) for \(what) during Downtime."
        case let .limit(id):
            request.itemID == nil ? "\(amount) on the \(applied?.limitNames[id] ?? "time") limit, for everything it counts."
                : "\(amount) for \(what) only, over the \(applied?.limitNames[id] ?? "time") limit."
        case .blocked: "\(amount) for \(what), though it isn't allowed."
        case .prohibited:
            if let mode = applied?.plan.prohibited?.mode, mode != Schedule.defaultModeName {
                "\(amount) for \(what), though it isn't allowed during \(mode)."
            } else {
                "\(amount) for \(what), though it isn't allowed now."
            }
        case .breakTime: request.itemID == nil ? "\(amount) of the break off, for the whole phone." : "\(amount) for \(what) during the break."
        case .alwaysAllow: "To always allow it."
        }
    }

    // MARK: - Always allow

    /// Today's unanswered request to always allow `itemID`.
    func pendingAlwaysAllow(_ itemID: UUID) -> TimeRequest? {
        let answered = Set(state?.grants.map(\.grant.requestID) ?? [])
        let today = DayKey(Date())
        return AppGroup.requests.readAll().last { request in
            DayKey(request.at) == today && !answered.contains(request.id) && request.reason == .alwaysAllow
                && request.itemID == itemID
        }
    }

    /// Queues a request to always allow `item` (`BlockReason.alwaysAllow`) and an alert for the parents, for the app
    /// to upload. `name`: what the kid's phone calls the app.
    func requestAlwaysAllow(_ item: TrackedItem, name: String, note: String? = nil) -> TimeRequest? {
        guard let kid = config.kid else { return nil }
        let request = TimeRequest(kidID: kid.id, itemID: item.id, reason: .alwaysAllow, minutes: nil, at: Date(),
                                  note: note)
        var body = "Always allow \(name), even during Downtime and over limits."
        if let note { body += " \u{201C}\(note)\u{201D}" }
        let alert = AlertRecord(kidID: kid.id, ruleID: nil, itemID: item.id, at: request.at,
                                title: "\(kid.displayName) asks to always allow an app", body: body)
        do {
            try AppGroup.requests.append(contentsOf: [request])
            try AppGroup.outbox.append(contentsOf: [alert])
            try? AppGroup.journal.append(.note("asked to always allow: \(item.id)"))
        } catch {
            try? AppGroup.journal.append(.note("request failed: \(error)"))
        }
        return request
    }

    /// The block page's "Ask for more time": what was blocked, written by the button's extension for ScreenThyme,
    /// which it opens next (the configuration extension can't write the App Group).
    struct Ask: Codable {
        var itemID: UUID?
        var categoryID: UUID?
        var at: Date

        static var url: URL { AppGroup.container.appending(path: "ask.json") }

        func save() {
            AppGroup.save(self, to: Self.url)
        }

        /// The ask from the last minute, once.
        static func take(now: Date = Date()) -> Ask? {
            defer { try? FileManager.default.removeItem(at: url) }
            guard let ask = AppGroup.load(Ask.self, from: url), now.timeIntervalSince(ask.at) < 60 else { return nil }
            return ask
        }
    }

    func target(_ ask: Ask) -> Target {
        let item = items.first { $0.id == ask.itemID }
        let category = items.first { $0.id == ask.categoryID }
        return Target(item: item, category: category, name: item?.displayName ?? category.map(name(of:)) ?? "This app")
    }

    func target(item: TrackedItem) -> Target {
        Target(item: item, category: categoryItem(nil, name: item.category), name: item.displayName)
    }

    static func describe(minutes: Int?) -> String { ThymeCore.MoreTime.describe(minutes: minutes) }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
