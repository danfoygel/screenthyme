import BugFilerUI
import SwiftUI
import ThymeCore

/// A kid's page (PLAN.md "A kid's page"). Its first screenful answers a parent's questions without scrolling: what the
/// kid asks for and got, the policy and the favorites, what's in use and what's left, and the day's timeline. The rest of
/// the day is below.
struct KidDayView: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    /// Opens the menu, on a tab or where it was last.
    let openMenu: (ParentMenuTab?) -> Void
    @State private var day = DayKey(Date())
    @State private var opened: KidPageRoute?

    var body: some View {
        // Every minute too, so times and what's left move on when nothing new arrives.
        TimelineView(.everyMinute) { _ in
            let page = KidPageState(kid: kid, day: day, model: model, now: Date())
            List {
                Group {
                    RequestsCard(kid: kid, day: day)
                    if let today = page.today {
                        KidCardPolicies(kid: kid, state: today) { opened = .schedule }
                            .walkthroughTarget("kidDay.policies").pageCard()
                    }
                    LimitsCard(kid: kid, page: page) { opened = $0 }
                    KidLanesCard(kid: kid, page: page) { opened = $0 }
                }
                .listSectionSpacing(8)
                rest(page)
            }
            .contentMargins(.top, 4, for: .scrollContent)
        }
        .navigationTitle(kid.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .walkthrough(Walkthroughs.kidDay(isToday: day == DayKey(Date()),
            hasPlaces: model.tracksLocation(kid.id) || model.locationDay(kid: kid.id, day: day) != nil), help: .kidDay)
        .bugButton()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { openMenu(nil) } label: { Label("Menu", systemImage: "gear") }
            }
            ToolbarItem(placement: .principal) { DayHeader(kid: kid, day: $day).walkthroughTarget("kidDay.day") }
        }
        .navigationDestination(item: $opened) { route in
            switch route {
            case .timeline: KidTimelineView(source: .family(kid), day: day)
            case .schedule: ScheduleView(kid: kid)
            case .limits: PolicyView(kid: kid)
            case let .app(item): AppDetailsView(item: item)
            }
        }
        .refreshable { await model.refresh() }
    }

    /// Below the first screenful: the day's totals, its schedule, and the ways further.
    @ViewBuilder private func rest(_ page: KidPageState) -> some View {
        totals(page)
        DayScheduleSection(kid: kid, day: day)
        Section { WalkthroughRows("kidDay.more") {
            NavigationLink { KidTimelineView(source: .family(kid), day: day) } label: {
                Label("Day timeline", systemImage: "calendar.day.timeline.left")
            }
            .walkthroughScrollAnchor("kidDay.more")
            NavigationLink { CategoryTimeView(source: .family(kid), day: day) } label: {
                Label("Time by category", systemImage: "chart.bar.horizontal.page")
            }
            NavigationLink { PickupsView(kid: kid, day: day) } label: {
                LabeledContent {
                    if let pickups = model.data.pickups(kid: kid.id, day: day) {
                        Text("\(pickups.pickups) · \(pickups.notifications)").monospacedDigit()
                    }
                } label: {
                    Label("Pickups and notifications", systemImage: "iphone.gen3.radiowaves.left.and.right")
                }
            }
            NavigationLink { PolicyHistoryView(kid: kid) } label: {
                Label("Change history", systemImage: "clock.arrow.circlepath")
            }
        } }
        Section {
            UsageHeatmapView(tint: kid.color, placeName: model.name(of:), refresh: model.data.revision) { range in
                let today = DayKey(Date())
                let days = range.days(today: today, first: model.data.firstSampleDay(kid: kid.id))
                return UsageHeatmap.build(today: today, now: Date(), days: days,
                                          stays: model.heatmapStays(kid: kid.id, days: days),
                                          samples: { model.data.samples(kid: kid.id, day: $0) },
                                          counts: { page.items[$0.itemID].map { $0.kind != .domain && !$0.isOverlay } ?? true })
            }
            .walkthroughTarget("kidDay.when")
        } header: {
            Text("When")
        } footer: {
            Text("All apps. " + UsageHeatmapView.footer)
        }
        DayLocationsSection(kid: kid, day: day, location: page.location)
        Section {
            NavigationLink("Rules and health") { KidSettingsView(kid: kid) }.walkthroughTarget("kidDay.health")
        }
    }

    private func totals(_ page: KidPageState) -> some View {
        let total = page.total
        return Section { WalkthroughRows("kidDay.totals") {
            LabeledContent("Apps (Apple's count)", value: Format.minutes(total.appMinutes))
            LabeledContent("Phone in use", value: Format.minutes(total.inUseMinutes))
            if total.uncountedMinutes > 0 {
                LabeledContent("Uncounted", value: Format.minutes(total.uncountedMinutes))
            }
            if total.hiddenMinutes > 0 {
                LabeledContent("Hidden", value: Format.minutes(total.hiddenMinutes))
            }
            // The night before this day.
            if let night = Overnight.rest(yesterday: model.timeline(kid: kid.id, day: day.adding(days: -1)).timeline.runs,
                                          today: page.timeline.runs, dayStart: day.start()) {
                // Not a LabeledContent, which would put the times under the label.
                HStack(spacing: 8) {
                    Label("Not used overnight", systemImage: "moon.zzz").labelIconToTitleSpacing(8)
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(Format.time(night.start)) – \(Format.time(night.end))").font(.subheadline)
                        Text(Format.hours(night.duration)).font(.footnote)
                    }
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityElement(children: .combine)
            }
        } } header: {
            Text("Totals").walkthroughScrollAnchor("kidDay.totals")
        } footer: {
            if !page.policy.uncounted.isEmpty {
                Text("Uncounted apps are left out of the day's total. Their time still shows under each one.")
            } else if total.hiddenMinutes > 0 {
                Text("Apps in Settings › Categories › Hidden are left out of the day's total and every list.")
            }
        }
    }
}

/// Where a tap on the page's cards leads.
enum KidPageRoute: Hashable {
    case timeline, schedule, limits
    case app(TrackedItem)
}

extension View {
    /// One card of a kid's page, as its list's own section: the view is the card's whole width.
    fileprivate func pageCard() -> some View {
        Section {
            frame(maxWidth: .infinity, alignment: .leading)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
        }
    }
}

/// What a kid's page shows of a day, worked out once each time it's drawn.
@MainActor
struct KidPageState {
    let day: DayKey
    let now: Date
    let items: [UUID: TrackedItem]
    let timeline: DayTimeline
    /// The policy that day.
    let policy: Policy
    let total: DayTotal
    /// The day's apps and websites, most used first. A browser's time on a website is the site's; apps in the Hidden
    /// category aren't listed.
    let used: [(id: UUID, minutes: Int)]
    /// Why each app is blocked now, or on an earlier day the limit it reached.
    let shielded: [UUID: AppDetails.Status]
    /// As of the day's end, for an earlier day.
    let limits: (allApps: LimitMeter?, others: [LimitMeter])
    let location: LocationDay?
    let axis: DayAxis
    /// The blocks the app rows draw, by app.
    let blocks: [UUID: [UsageBlock]]
    let hours: [(hour: Date, minutes: Double)]
    /// Empty when Screen Time rules were off.
    let band: [PolicyStretch]
    /// Today only.
    let today: KidCardState?

    init(kid: Kid, day: DayKey, model: AppModel, now: Date) {
        let data = model.data
        let isToday = day == DayKey(now)
        let today = isToday ? KidCardState(kid: kid, model: model, now: now) : nil
        let timeline = model.timeline(kid: kid.id, day: day).timeline
        let items = data.items(for: kid.id)
        let moves = data.categoryMoves
        let isListed = { (id: UUID) in items[id].map { !moves.isHidden($0, in: items) } ?? true }
        let policy = data.policy(on: day, kid: kid.id)
        self.day = day
        self.now = now
        self.items = items
        self.timeline = timeline
        self.policy = policy
        self.today = today
        total = DayTotal(timeline, items: items, policy: policy,
                         mirrored: data.webMirrored(kid: kid.id, items: items, today: day))
        let used = timeline.attributed.filter { isListed($0.key) }.sorted { $0.value.seconds > $1.value.seconds }
        self.used = used.map { ($0.key, $0.value.minutes) }

        let ids = used.map(\.key)
        if let today {
            limits = today.limits
            shielded = Self.timeShielded(ids, items: items, policy: today.policy, plan: today.plan)
        } else if let then = data.storedPolicy(for: kid.id, at: day.end().addingTimeInterval(-1))?.followingNewTokens(items: items),
                  then.enabled {
            // By the policy in force at the day's end and that day's use and answers.
            let plan = AppDetailsData.parentPlan(data, kid: kid.id, items: items, policy: then,
                                                 now: day.end().addingTimeInterval(-1))
            limits = LimitMeter.forCard(policy: then, plan: plan)
            shielded = Self.limitsReached(ids, items: items, policy: then, plan: plan)
        } else {
            limits = (nil, [])
            shielded = [:]
        }

        location = model.locationDay(kid: kid.id, day: day, timeline: timeline, now: now)
        let interval = DateInterval(start: day.start(), end: day.end())
        let listed = timeline.blocks.filter { isListed($0.itemID) }
        blocks = Dictionary(grouping: listed.filter(\.isOwnUse), by: \.itemID)
        axis = DayAxis(day: interval, use: listed.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) })
        hours = axis.hourlyMinutes(InUseStrip.stretches(listed, websites: Set(items.values.filter { $0.kind == .domain }.map(\.id))))
        if policy.enabled {
            let slots = policy.schedule.slots(on: interval.start)
            band = policy.schedule.band(
                day: interval,
                applications: model.applications(of: slots, schedule: policy.schedule, kid: kid.id, now: now),
                overrides: data.heldOverrides(kid: kid.id, from: interval.start, through: min(now, interval.end)),
                policies: data.familyPolicies.all, downtime: policy.downtime, now: now)
        } else {
            band = []
        }
    }

    /// The apps Downtime or a limit shields now, with why.
    private static func timeShielded(_ ids: [UUID], items: [UUID: TrackedItem], policy: Policy,
                                     plan: EnforcementPlan) -> [UUID: AppDetails.Status] {
        guard policy.enabled else { return [:] }
        let exempt = Enforcer.exemptItems(items)
        var result: [UUID: AppDetails.Status] = [:]
        for id in ids {
            guard let item = items[id] else { continue }
            let details = AppDetails(item: item, items: items, policy: policy, exempt: exempt)
            // An app over a limit shows the limit even in Downtime: the limit is the more useful news.
            if let limit = details.limitReached(in: plan, policy: policy) {
                result[id] = .limit(name: limit.name)
                continue
            }
            let status = details.status(in: plan, policy: policy)
            switch status {
            case .downtime, .limit: result[id] = status
            default: break
            }
        }
        return result
    }

    private static func limitsReached(_ ids: [UUID], items: [UUID: TrackedItem], policy: Policy,
                                      plan: EnforcementPlan) -> [UUID: AppDetails.Status] {
        let exempt = Enforcer.exemptItems(items)
        var result: [UUID: AppDetails.Status] = [:]
        for id in ids {
            guard let item = items[id], let limit = AppDetails(item: item, items: items, policy: policy, exempt: exempt)
                .limitReached(in: plan, policy: policy) else { continue }
            result[id] = .limit(name: limit.name)
        }
        return result
    }
}

/// The title bar's middle: the kid, the day (tap it to pick one), and a day back or on.
private struct DayHeader: View {
    let kid: Kid
    @Binding var day: DayKey
    @State private var picking = false

    var body: some View {
        let today = DayKey(Date())
        HStack(spacing: 2) {
            arrow("Previous day", "chevron.left") { day = day.adding(days: -1) }
            Button { picking = true } label: {
                VStack(spacing: 0) {
                    HStack(spacing: 5) {
                        Circle().fill(kid.color).frame(width: 10, height: 10)
                        Text(kid.displayName).font(.headline)
                    }
                    Text(name(of: day, today: today)).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentShape(.rect)
            }
            .accessibilityHint("Picks a day")
            .popover(isPresented: $picking) {
                DatePicker("Day", selection: Binding(get: { day.start() }, set: {
                    day = DayKey($0)
                    picking = false
                }), in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .frame(width: 320)
                    .padding()
                    .presentationCompactAdaptation(.popover)
            }
            arrow("Next day", "chevron.right") { day = day.adding(days: 1) }
                .disabled(day >= today)
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func arrow(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                .frame(width: 32, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel(label)
    }

    private func name(of day: DayKey, today: DayKey) -> String {
        let date = day.start().formatted(.dateTime.month(.abbreviated).day())
        if day == today { return "Today, \(date)" }
        if day == today.adding(days: -1) { return "Yesterday" }
        return day.start().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

// MARK: Requests

/// The requests waiting for an answer, answered here, then a row for each approval of the day, a parent's or the kid's
/// own. No card without either.
private struct RequestsCard: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    let day: DayKey
    @State private var details: RequestDetails?

    var body: some View {
        let now = Date()
        let waiting = day == DayKey(now) ? model.data.openRequests(now: now).filter { $0.kidID == kid.id } : []
        let approved = model.data.grants.values.filter { $0.kidID == kid.id && $0.approved && DayKey($0.at) == day }
            .sorted { $0.at > $1.at }
        if !waiting.isEmpty || !approved.isEmpty {
            VStack(spacing: 0) {
                ForEach(waiting) { request in
                    WaitingRequest(kid: kid, request: request) { details = RequestDetails(id: request.id) }
                    if request.id != waiting.last?.id { Divider() }
                }
                if !approved.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(approved) { grant in
                            ApprovedRow(kid: kid, grant: grant) { details = RequestDetails(id: grant.requestID) }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .sheet(item: $details) { RequestDetailsSheet(kid: kid, id: $0.id) }
            .walkthroughTarget("kidDay.requests")
            .pageCard()
        }
    }
}

private struct RequestDetails: Identifiable {
    /// The request's.
    let id: UUID
}

/// A request waiting for an answer: what, why, the kid's words, and the three answers.
private struct WaitingRequest: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    let request: TimeRequest
    let open: () -> Void
    @State private var changing = false

    var body: some View {
        let item = request.itemID.flatMap { model.data.items[$0] }
        VStack(alignment: .leading, spacing: 9) {
            Button(action: open) {
                HStack(spacing: 9) {
                    RequestIcon(item: item, reason: request.reason, size: 34)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(MoreTime.title(of: request, kid: kid.displayName, item: item.map { model.name(of: $0) }))
                            .font(.callout.weight(.semibold))
                            .lineLimit(2)
                        Text(why).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        if let note = request.note {
                            Text("\u{201C}\(note)\u{201D}").font(.footnote).italic().lineLimit(2)
                        }
                    }
                    .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the request")
            HStack(spacing: 8) {
                answer("Decline", color: .red) { reply(false, nil) }
                if request.reason == .alwaysAllow {
                    answer("Always allow", color: .blue, filled: true) { reply(true, nil) }
                } else {
                    answer("Change", color: .blue) { changing = true }
                    answer("Approve", color: .blue, filled: true) { reply(true, request.minutes) }
                }
            }
            .padding(.vertical, -Self.reach)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.blue.opacity(0.15))
        .sheet(isPresented: $changing) {
            ChangeTimeSheet(minutes: request.minutes, reason: request.reason, title: "Change the time",
                            header: "How much more time", confirm: "Approve",
                            footer: "\(kid.displayName) asked for \(MoreTime.describe(minutes: request.minutes)).") { reply(true, $0) }
        }
    }

    /// "During Bedtime, asked 2 minutes ago"
    private var why: String {
        RequestRow.describe(request.reason, itemID: request.itemID, policy: model.data.policy(for: request.kidID),
                            familyPolicies: model.data.familyPolicies.all).capitalizedFirstLetter
            + ", asked \(Format.relative(request.at))"
    }

    /// How far above and below a button a tap still counts: 34 pt tall, it takes taps over 44.
    private static let reach: CGFloat = 5

    private func answer(_ title: String, color: Color, filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, minHeight: 34)
                .foregroundStyle(filled ? .white : CardColor.readable(color, darker: 0.15))
                .background(filled ? color.mix(with: .black, by: 0.15) : Color(.secondarySystemGroupedBackground), in: .capsule)
                .padding(.vertical, Self.reach)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func reply(_ approved: Bool, _ minutes: Int?) {
        Task { await model.answer(request, approved: approved, minutes: minutes) }
    }
}

/// An approval of the day in one line: what for, how much, by whom and when.
private struct ApprovedRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    let kid: Kid
    let grant: TimeGrant
    let open: () -> Void

    var body: some View {
        let item = grant.itemID.flatMap { model.data.items[$0] }
        let ended = grant.endedAt != nil
        Button(action: open) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: 6))
            layout {
                HStack(spacing: 8) {
                    RequestIcon(item: item, reason: grant.reason, size: 22)
                    // A long name gives way, not the amount or who approved it.
                    HStack(spacing: 6) {
                        Text(name(item))
                        Text(amount).fontWeight(.semibold).fixedSize()
                    }
                    .strikethrough(ended)
                    .foregroundStyle(ended ? .secondary : .primary)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
                HStack(spacing: 5) {
                    if grant.isSelfApproved {
                        // Not a Label, which draws only its icon here.
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
                            Text("Self-approved")
                        }
                        .foregroundStyle(CardColor.orange)
                    } else {
                        Text(grant.by)
                    }
                    Text(Format.time(grant.at)).monospacedDigit()
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize()
            }
            .font(.subheadline)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(ended ? "Ended early" : "")
        .accessibilityHint("Opens the approval, to change or end it while it runs")
    }

    /// The app; for more time on a whole limit or the whole phone, that.
    private func name(_ item: TrackedItem?) -> String {
        if let item { return model.name(of: item) }
        let policy = model.data.policy(for: kid.id)
        switch grant.reason {
        case let .limit(id): return policy.limits.first { $0.id == id }.map { "\($0.name) limit" } ?? "A deleted limit"
        case let .downtime(id): return policy.downtime.first { $0.id == id }?.name ?? "Downtime"
        case .breakTime: return "Break"
        default: return "Whole phone"
        }
    }

    private var amount: String {
        if grant.reason == .alwaysAllow { return "Always Allowed" }
        return grant.minutes.map { "+" + MoreTime.short(minutes: $0) } ?? MoreTime.restPhrase(for: grant.reason)
    }
}

/// The icon of the app asked for, or a symbol for a whole limit or the whole phone.
private struct RequestIcon: View {
    let item: TrackedItem?
    let reason: BlockReason
    let size: CGFloat

    var body: some View {
        Group {
            if let icon = item.flatMap(ItemIcon.icon) {
                ItemIcon(icon: icon, size: size)
            } else {
                Image(systemName: symbol).font(.system(size: size * 0.6)).foregroundStyle(.secondary)
                    .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch reason {
        case .limit: "hourglass"
        case .downtime: "moon"
        case .breakTime: "pause.circle"
        default: "iphone"
        }
    }
}

/// A request in full, with everything Alerts › Requests shows of it: to answer while it waits, to change or end while
/// it runs.
private struct RequestDetailsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let kid: Kid
    let id: UUID

    var body: some View {
        let now = Date()
        let request = model.data.requests[id], grant = model.data.grants[id]
        NavigationStack {
            List {
                if let grant, grant.mightBeRunning(at: now) {
                    RunningGrantRow(grant: grant, note: request?.note)
                } else if let request, grant == nil, model.data.state(of: request, now: now) == .open {
                    RequestRow(request: request)
                } else if let request {
                    AnsweredRequestRow(request: request, now: now, isNew: false)
                } else if let grant {
                    Text("\(grant.by) gave \(kid.displayName) \(MoreTime.describe(minutes: grant.givenMinutes)).")
                }
            }
            .navigationTitle("Request")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        // Answered, changed or ended: the page shows it.
        .onChange(of: grant) { dismiss() }
    }
}

// MARK: Now and limits

/// What's in use now and the phone itself, then the all-apps limit as a ring beside the other limits' bars.
private struct LimitsCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let kid: Kid
    let page: KidPageState
    let open: (KidPageRoute) -> Void
    private static let shown = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let today = page.today { now(today).walkthroughTarget("kidDay.now") }
            Button { open(.limits) } label: {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(spacing: 16))
                layout {
                    TodayRing(limit: page.limits.allApps, total: page.total.minutes, isCompact: true, isPast: page.today == nil)
                    limits
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Screen Time")
            .walkthroughTarget("kidDay.limits")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .pageCard()
    }

    private func now(_ state: KidCardState) -> some View {
        HStack(spacing: 8) {
            Button { if let app = state.appNow { open(.app(app)) } } label: {
                HStack(spacing: 9) {
                    Group {
                        if let icon = state.appNow.flatMap(ItemIcon.icon) {
                            ItemIcon(icon: icon, size: 34)
                                .overlay { RoundedRectangle(cornerRadius: 34 * 5 / 22).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
                        } else {
                            Image(systemName: "iphone").font(.title2).foregroundStyle(.secondary).frame(width: 34, height: 34)
                        }
                    }
                    .opacity(state.live.inUse ? 1 : 0.5)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        if state.live.inUse {
                            InUseTitle(state: state)
                            .font(.headline)
                            Text(state.inUseText).font(.footnote.weight(.semibold)).foregroundStyle(CardColor.green)
                        } else {
                            Text("Not in use").font(.headline)
                            HStack(spacing: 0) {
                                if let app = state.appNow, state.lastUsed != nil {
                                    ItemName(item: app, showIcon: false)
                                    Text(", ")
                                }
                                Text(state.lastUsedText).layoutPriority(1)
                            }
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 4)
            KidPhoneStatus(kid: kid, state: state)
        }
    }

    private var limits: some View {
        let others = page.limits.others
        return VStack(alignment: .leading, spacing: 8) {
            if others.isEmpty {
                Text(page.limits.allApps == nil ? "No limits" : "No other limits").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(others.prefix(Self.shown), id: \.limitID) { LimitBar(limit: $0, isPast: page.today == nil) }
            if others.count > Self.shown {
                Text("\(others.count - Self.shown) more").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A limit's name, what's left of it, and a bar that fills as it's used, colored as the ring is.
private struct LimitBar: View {
    let limit: LimitMeter
    let isPast: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(limit.name)
                Spacer(minLength: 4)
                Text(value)
                    .monospacedDigit()
                    .foregroundStyle(limit.isUsedUp ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .layoutPriority(1)
            }
            .font(.footnote)
            .lineLimit(1)
            GeometryReader { geometry in
                let width = geometry.size.width
                let used = width * (limit.isUsedUp ? 1 : limit.fraction)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.systemFill))
                    ZStack(alignment: .leading) {
                        if let goal = limit.goalFraction {
                            Rectangle().fill(.yellow).frame(width: used)
                            Rectangle().fill(.green).frame(width: min(used, width * goal))
                        } else {
                            Rectangle().fill(limit.isUsedUp ? .red : limit.fraction >= 0.85 ? .orange : .blue).frame(width: used)
                        }
                    }
                    .clipShape(.capsule)
                }
                // An overlay: the mark is taller than the bar.
                .overlay(alignment: .leading) {
                    if let goal = limit.goalFraction {
                        Capsule().fill(.primary).frame(width: 3, height: 12)
                            .padding(.horizontal, 1.5)
                            .background(Color(.secondarySystemGroupedBackground))
                            .offset(x: min(width - 6, max(0, width * goal - 3)))
                    }
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(limit.name): \(value)" + (limit.goal.map { ", goal \(Format.minutes($0))" } ?? ""))
    }

    private var value: String {
        let budget = limit.budget ?? 0
        if limit.isUsedUp { return "Used up (\(CardFormat.short(budget)))" }
        return isPast ? "\(CardFormat.short(limit.used)) of \(CardFormat.short(budget))" : "\(Format.minutes(limit.left ?? 0)) left"
    }
}

// MARK: Timeline

/// The day across one time axis: the policy and place then, the phone's use by hour, and a row for each app.
private struct KidLanesCard: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    let page: KidPageState
    let open: (KidPageRoute) -> Void
    @State private var showsAll = false
    @ScaledMetric(relativeTo: .subheadline) private var nameWidth: CGFloat = 92
    @ScaledMetric(relativeTo: .subheadline) private var minutesWidth: CGFloat = 52
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 27
    private static let shown = 5
    private static let gap: CGFloat = 6
    private static let barsHeight: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            lanes
                .background { gridlines }
                .overlay { nowLine }
            more
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, page.used.count > Self.shown ? 0 : 10)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .pageCard()
    }

    private var lanes: some View {
        VStack(spacing: 0) {
            Button { open(.timeline) } label: { top.contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Phone in use \(Format.minutes(page.total.minutes))")
                .accessibilityHint("Opens the day timeline")
                .walkthroughTarget("kidDay.timeline")
            ForEach(showsAll ? page.used[...] : page.used.prefix(Self.shown), id: \.id) { row($0.id, minutes: $0.minutes).walkthroughArea("kidDay.apps") }
            if page.used.isEmpty {
                Text("No app use recorded.").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder private var more: some View {
        if page.used.count > Self.shown {
            Button { showsAll.toggle() } label: {
                HStack(spacing: 5) {
                    Text(showsAll ? "Show less" : "Show more")
                    Image(systemName: showsAll ? "chevron.up" : "chevron.down").font(.caption.bold())
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
                .frame(maxWidth: .infinity, minHeight: 34)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    /// The name, the lane and the minutes, on the same columns in every row.
    private func columns(_ name: some View, _ lane: some View, _ minutes: some View) -> some View {
        HStack(spacing: Self.gap) {
            name.frame(width: nameWidth, alignment: .leading)
            lane.frame(maxWidth: .infinity)
            minutes.frame(width: minutesWidth, alignment: .trailing)
        }
        .lineLimit(1)
    }

    private var top: some View {
        VStack(spacing: 3) {
            if !page.band.isEmpty {
                columns(bandTitle("Policy"), policies, Color.clear.frame(height: 1))
            }
            if let location = page.location {
                columns(bandTitle("Place"), places(location), Color.clear.frame(height: 1))
            }
            columns(Color.clear.frame(height: 1), hours, Color.clear.frame(height: 1)).padding(.top, 5)
            columns(
                VStack(alignment: .leading, spacing: 0) {
                    Text("Phone in use").font(.footnote.weight(.semibold))
                    Text("by hour").font(.caption2).foregroundStyle(.secondary)
                },
                bars,
                Text(CardFormat.short(page.total.minutes)).font(.footnote.weight(.semibold)).monospacedDigit())
        }
        .padding(.bottom, 4)
    }

    private func bandTitle(_ title: String) -> some View {
        Text(title).font(.footnote).foregroundStyle(.secondary)
    }

    // MARK: The lanes

    private func lane(@ViewBuilder _ content: @escaping (CGFloat) -> some View) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) { content(geometry.size.width) }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
    }

    private var policies: some View {
        lane { width in
            ForEach(page.band, id: \.interval.start) { stretch in
                let look = look(of: stretch)
                BandPiece(name: stretch.name, symbol: stretch.kind == .downtime ? "moon.fill" : nil,
                          fill: look.fill, text: look.text)
                    .placed(from: page.axis.fraction(stretch.interval.start), to: page.axis.fraction(stretch.interval.end), in: width)
            }
        }
        .frame(height: 18)
    }

    private func look(of stretch: PolicyStretch) -> (fill: Color, text: Color) {
        let color: Color
        switch stretch.kind {
        case .standard: return (Color(.systemFill), .secondary)
        case .downtime: return (.indigo.mix(with: .black, by: 0.4), .white)
        case let .scheduled(_, policy): color = policy.flatMap { model.data.familyPolicies.all[$0]?.color?.color } ?? .blue
        case let .override(policy): color = model.data.familyPolicies.all[policy]?.color?.color ?? .orange
        }
        return (color.opacity(0.22), CardColor.readable(color))
    }

    private func places(_ location: LocationDay) -> some View {
        lane { width in
            ForEach(location.stays.filter { $0.whereabouts != .unknown }, id: \.start) { stay in
                BandPiece(name: stay.whereabouts == .elsewhere ? "Other" : model.name(of: stay.whereabouts), symbol: nil,
                          fill: Color(.systemFill), text: .secondary)
                    .placed(from: page.axis.fraction(stay.start), to: page.axis.fraction(stay.end), in: width)
            }
        }
        .frame(height: 18)
    }

    /// The labels, over a tick for every hour, taller every third.
    private var hours: some View {
        lane { width in
            ForEach(page.axis.labels, id: \.self) { hour in
                Text(hour.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted))))
                    .font(.footnote.bold())
                    .monospacedDigit()
                    .fixedSize()
                    .position(x: width * page.axis.fraction(hour), y: 8)
            }
            ForEach(page.axis.ticks, id: \.at) { tick in
                Rectangle().fill(tick.isMajor ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                    .frame(width: 1, height: tick.isMajor ? 6 : 3)
                    .offset(x: width * page.axis.fraction(tick.at) - 0.5, y: 18)
            }
        }
        .frame(height: 25)
    }

    private var bars: some View {
        lane { width in
            let step = page.hours.isEmpty ? 0 : width / CGFloat(page.hours.count)
            ForEach(page.hours, id: \.hour) { hour in
                if hour.minutes >= 0.5 {
                    let height = max(2, Self.barsHeight * hour.minutes / 60)
                    UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2).fill(.blue)
                        .frame(width: max(1, step - 2), height: height)
                        .offset(x: width * page.axis.fraction(hour.hour) + 1, y: Self.barsHeight - height)
                }
            }
            Rectangle().fill(Color(.systemGray3)).frame(height: 1).offset(y: Self.barsHeight)
        }
        .frame(height: Self.barsHeight + 1)
    }

    private func row(_ id: UUID, minutes: Int) -> some View {
        let item = page.items[id]
        return Button { if let item, item.kind != .category { open(.app(item)) } } label: {
            columns(
                ItemName(item: item, iconSlot: 20).minimumScaleFactor(0.85),
                ZStack {
                    Capsule().fill(Color(.systemFill).opacity(0.6)).frame(height: 8)
                    UsageMarks(axis: page.axis, blocks: page.blocks[id] ?? []).fill(.blue).frame(height: 14)
                },
                HStack(spacing: 3) {
                    TimeShieldIcon(status: page.shielded[id]).font(.caption2)
                    Text(minutes < 60 ? Format.minutes(minutes) : CardFormat.short(minutes))
                        .monospacedDigit().foregroundStyle(.secondary)
                })
                .font(.footnote)
                .frame(height: rowHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens its details")
    }

    /// A faint line down the rows at each label.
    private var gridlines: some View {
        columns(Color.clear, lane { width in
            ForEach(page.axis.labels, id: \.self) { hour in
                Rectangle().fill(Color(.separator).opacity(0.4)).frame(width: 0.5)
                    .offset(x: width * page.axis.fraction(hour))
            }
        }, Color.clear)
            .padding(.top, gridTop)
            .accessibilityHidden(true)
    }

    /// Below the hours' ticks.
    private var gridTop: CGFloat {
        CGFloat((page.band.isEmpty ? 0 : 1) + (page.location == nil ? 0 : 1)) * 21 + 5 + 25
    }

    @ViewBuilder private var nowLine: some View {
        if page.today != nil {
            columns(Color.clear, lane { width in
                let x = width * page.axis.fraction(page.now)
                Rectangle().fill(.red).frame(width: 1.5).offset(x: x - 0.75)
                Circle().fill(.red).frame(width: 7, height: 7).offset(x: x - 3.5, y: -3)
            }, Color.clear)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// An app's use along the axis, as one shape: a day can have hundreds of blocks.
private struct UsageMarks: Shape {
    let axis: DayAxis
    let blocks: [UsageBlock]
    /// So the shortest use still shows.
    private static let least: CGFloat = 2.5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for block in blocks {
            let start = rect.width * axis.fraction(block.start), end = rect.width * axis.fraction(block.end)
            let width = max(Self.least, end - start)
            path.addRect(CGRect(x: min(start, rect.width - width), y: rect.minY, width: width, height: rect.height))
        }
        return path
    }
}

/// A stretch of the Policy or Place band, named where the name fits.
private struct BandPiece: View {
    let name: String
    let symbol: String?
    let fill: Color
    let text: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 5).fill(fill)
            .overlay {
                ViewThatFits(in: .horizontal) {
                    Text(name).padding(.horizontal, 2)
                    if let symbol { Image(systemName: symbol) }
                    Text(name).frame(minWidth: 30, idealWidth: 30, maxWidth: .infinity)
                    Color.clear.frame(width: 0)
                }
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(text)
            }
    }

    /// Between two fractions of a lane, a hair apart from its neighbours.
    func placed(from: Double, to: Double, in width: CGFloat) -> some View {
        frame(width: max(0, width * (to - from) - 1.5)).offset(x: width * from)
    }
}

extension AppModel {
    /// An app's or website's name as text, the family's own first.
    fileprivate func name(of item: TrackedItem) -> String {
        AppCatalog.shared.name(of: item, in: data.items) ?? item.displayName
    }
}
