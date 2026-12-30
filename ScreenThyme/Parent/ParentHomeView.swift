import BugFilerUI
import SwiftUI
import ThymeCore

/// The Kids screen (PLAN.md "The Kids screen"): a card for each kid, two to a screen, with what a parent needs from day
/// to day. Tapping a card opens the kid's day, for the rest.
struct ParentHomeView: View {
    @Environment(AppModel.self) private var model
    /// Opens the menu, on a tab or where it was last.
    let openMenu: (ParentMenuTab?) -> Void
    /// The kid whose day is open.
    @State private var opened: Kid?
    /// The screen between the title bar and the bottom's safe area.
    @State private var visibleHeight: CGFloat = 0
    private static let cardSpacing: CGFloat = 12
    private static let edgePadding: CGFloat = 4
    /// What makes two cards fill the screen.
    private var cardHeight: CGFloat { max(0, (visibleHeight - Self.cardSpacing) / 2 - Self.edgePadding) }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Every minute too, so times and what's next move on when nothing new arrives.
                TimelineView(.everyMinute) { _ in
                    VStack(spacing: Self.cardSpacing) {
                        if model.config.family == nil {
                            notice { Text("Set up your family in Settings (the gear above), then send the invite to each kid's Apple Account.") }
                        }
                        // With no cards yet, a first sync says here how far it is, not only behind the title bar's spinner.
                        if model.data.kids.isEmpty, model.data.isRebuilding { notice { RebuildingNotice() } }
                        ForEach(model.data.sortedKids) { kid in
                            KidCard(kid: kid, minHeight: cardHeight, isToured: kid.id == model.data.sortedKids.first?.id) { opened = kid }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, Self.edgePadding)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visibleHeight = $0 }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Kids")
            .navigationBarTitleDisplayMode(.inline)
            .walkthrough(Walkthroughs.kids(hasKids: !model.data.kids.isEmpty), help: .kids)
            .bugButton()
            // After the bug button's, so it's to the left of the bug.
            .toolbar { ToolbarItem(placement: .topBarTrailing) { NoticesButton() } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { openMenu(nil) } label: { Label("Menu", systemImage: "gear") }
                }
                // Only while there's something new in Alerts, which has no tab here to carry the count.
                let unseen = model.unseenAlerts
                if unseen > 0 {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { openMenu(.alerts) } label: { Label("Alerts", systemImage: "bell") }
                            .badge(unseen)
                            .accessibilityValue("\(unseen) new")
                    }
                }
            }
            .refreshable { await model.refresh() }
            .navigationDestination(item: $opened) { KidDayView(kid: $0, openMenu: openMenu) }
            .overlay {
                if model.data.kids.isEmpty && model.config.family != nil && !model.data.isRebuilding {
                    ContentUnavailableView("No kids yet", systemImage: "iphone",
                                           description: Text("Kids appear once their phone joins the family."))
                }
            }
        }
    }

    private func notice(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26))
    }
}

/// Beside the title bar's bug: a warning triangle while iCloud can't be reached or a phone runs an old build,
/// a spinner while only a long sync is under way, nothing otherwise. Tapping it says what.
private struct NoticesButton: View {
    @Environment(AppModel.self) private var model
    @State private var showing = false

    var body: some View {
        let warns = model.offlineNotice != nil || model.outdatedBuilds != nil
        let syncing = model.data.isRebuilding || model.catchUpNotice != nil
        if warns || syncing {
            Button { showing = true } label: {
                Group {
                    if warns {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    } else {
                        ProgressView()
                    }
                }
                .walkthroughTarget("kids.notices")
            }
            .accessibilityLabel(warns ? "Warnings" : "Syncing")
            .popover(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 14) {
                    OfflineNoticeView()
                    OutdatedBuildsNotice()
                    RebuildingNotice()
                    CatchUpNoticeView()
                }
                .warningPopover()
            }
        }
    }
}

extension View {
    /// The Kids screen's small lists of what's wrong, beside the triangle they're for.
    func warningPopover() -> some View {
        fixedSize(horizontal: false, vertical: true)
            .frame(width: 280, alignment: .leading)
            .padding(18)
            .presentationCompactAdaptation(.popover)
            // Solid: the cards behind make glass hard to read through.
            .presentationBackground(Color(.secondarySystemGroupedBackground))
    }
}

/// One kid's card: what's in use now, the last hour (or today), what's left of today's limits, the
/// policy in effect and what's
/// next, and the favorite policies, which apply from here. Room to spare goes to more apps and limits (`CardRows`).
private struct KidCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    let kid: Kid
    /// The card's height, unless what it must show needs more.
    let minHeight: CGFloat
    /// Whether the screen's tour points at this card: the first.
    let isToured: Bool
    /// Opens the kid's day.
    let open: () -> Void

    var body: some View {
        let state = KidCardState(kid: kid, model: model, now: Date())
        FillsHeight(height: minHeight) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    header(state)
                    ViewThatFits(in: .vertical) {
                        ForEach(CardRows.choices(apps: state.recent.items.count, limits: state.limits.others.count), id: \.self) {
                            today(state, rows: $0)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)
                .frame(maxHeight: .infinity, alignment: .top)
                KidCardPolicies(kid: kid, state: state).fixedSize(horizontal: false, vertical: true)
                    .walkthroughTarget(tour("kids.policies"))
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 26))
        .contentShape(.rect(cornerRadius: 26))
        .onTapGesture(perform: open)
    }

    /// The name of a part for the tour, on the card it points at.
    private func tour(_ name: String) -> String? { isToured ? name : nil }

    private func today(_ state: KidCardState, rows: CardRows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        TodayRing(limit: state.limits.allApps, total: state.total).walkthroughTarget(tour("kids.ring"))
                        use(state, rows: rows).walkthroughTarget(tour("kids.use"))
                    }
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        TodayRing(limit: state.limits.allApps, total: state.total).walkthroughTarget(tour("kids.ring"))
                        use(state, rows: rows).walkthroughTarget(tour("kids.use"))
                    }
                }
            }
            // At its own height: offered less, a text that may shrink does.
            .fixedSize(horizontal: false, vertical: true)
            // Room for less than a row goes above and below the limits.
            Spacer(minLength: 8)
            otherLimits(state, rows: rows).fixedSize(horizontal: false, vertical: true)
                .walkthroughTarget(tour("kids.limits"))
            Spacer(minLength: 0)
        }
    }

    private func header(_ state: KidCardState) -> some View {
        HStack(spacing: 8) {
            Circle().fill(kid.color).frame(width: 12, height: 12)
            Button(action: open) { Text(kid.displayName).font(.title3.bold()).lineLimit(1) }
                .buttonStyle(.plain)
                .layoutPriority(1)
                .accessibilityHint("Opens the day")
            if kid.isTest { Text("TEST").font(.caption2.bold()).foregroundStyle(.orange) }
            Spacer(minLength: 4)
            HStack(spacing: 8) { KidPhoneStatus(kid: kid, state: state) }.walkthroughTarget(tour("kids.status"))
            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
    }

    /// What's in use now, then the last hour's apps, or today's when it wasn't used in the hour.
    private func use(_ state: KidCardState, rows: CardRows) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Group {
                    if let icon = state.appNow.flatMap(ItemIcon.icon) {
                        ItemIcon(icon: icon, size: 38)
                            // A white icon's edge, on a white card.
                            .overlay { RoundedRectangle(cornerRadius: 38 * 5 / 22).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
                    } else {
                        Image(systemName: "iphone").font(.title2).foregroundStyle(.secondary).frame(width: 38, height: 38)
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
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                // Today's figure is the day's total, as the ring counts it.
                row(Text(state.recent.isToday ? "Today" : "Last hour").bold(),
                    Text(state.recent.isToday ? Format.minutes(state.total)
                        : state.recent.isUnknown ? "—" : recentTime(state.recent.minutes)).bold())
                    .font(.footnote)
                ForEach(state.recent.items.prefix(rows.apps)) { used in
                    HStack(spacing: 7) {
                        ItemName(item: state.items[used.id], iconSlot: 22).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(recentTime(used.minutes)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    }
                    .font(.footnote)
                    .frame(minHeight: 22)
                }
                // Under the names, past the icons.
                if rows.moreApps > 0 { more(rows.moreApps).padding(.leading, 29) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A stretch of the last hour's use that rounds to no minutes was still use.
    private func recentTime(_ minutes: Int) -> String {
        minutes > 0 ? Format.minutes(minutes) : "Under 1 min"
    }

    /// The kid's own approvals today, then the other limits nearest their end.
    @ViewBuilder private func otherLimits(_ state: KidCardState, rows: CardRows) -> some View {
        let limits = state.limits.others.prefix(rows.limits)
        if state.selfApproved > 0 || !limits.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                if state.selfApproved > 0 {
                    Label(state.selfApproved == 1 ? "Self-approved more time today" : "Self-approved more time \(state.selfApproved) times today",
                          systemImage: "exclamationmark.triangle.fill")
                        .labelIconToTitleSpacing(6)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CardColor.orange)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                ForEach(limits, id: \.limitID) { limitRow($0) }
                if rows.moreLimits > 0 { more(rows.moreLimits) }
            }
        }
    }

    private func more(_ count: Int) -> some View {
        Text("+\(count) more").font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private func limitRow(_ limit: LimitMeter) -> some View {
        if let budget = limit.budget {
            row(Text(limit.name).foregroundStyle(.secondary),
                limit.isUsedUp ? Text("Used up (\(CardFormat.short(budget)))").foregroundStyle(.red)
                    : Text("\(Format.minutes(limit.left ?? 0)) left")
                        .foregroundStyle(limit.fraction >= 0.85 ? AnyShapeStyle(CardColor.orange) : AnyShapeStyle(.secondary)))
                .font(.footnote)
        }
    }

    private func row(_ title: some View, _ value: some View) -> some View {
        HStack(spacing: 8) {
            title.lineLimit(1)
            Spacer(minLength: 4)
            value.monospacedDigit().fixedSize()
        }
    }
}

/// Offers its one view `height`, for a `ViewThatFits` in it to fill, and grows when that isn't enough. (A minimum height
/// in a scroll view would offer it no height at all, and everything fits in that.)
private struct FillsHeight: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: height)) ?? .zero
        return CGSize(width: size.width, height: max(height, size.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The kid's phone itself: connected nearby, last heard from, battery, and a triangle when something's wrong. Not at the
/// largest text sizes, where it would leave no room for the name.
struct KidPhoneStatus: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    let state: KidCardState
    @State private var showingWarnings = false

    var body: some View {
        Group {
            if model.nearby.isConnected(kid: kid.id) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.footnote.bold())
                    .foregroundStyle(CardColor.green)
                    .accessibilityLabel("Connected now")
            }
            LastHeardLabel(at: model.lastHeard(kid: kid.id))
            if let battery = state.battery {
                CardBattery(reading: battery, lowPowerMode: state.lowPowerMode)
            }
            if !state.warnings.isEmpty {
                Button { showingWarnings = true } label: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(10)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(-10)
                .accessibilityLabel("\(kid.displayName)'s phone needs attention")
                .popover(isPresented: $showingWarnings) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(kid.displayName)'s phone").font(.headline)
                        ForEach(state.warnings, id: \.self) { Text($0.summary).font(.subheadline) }
                    }
                    .warningPopover()
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// Everything a card shows, worked out once each time it's drawn; the top of a kid's page for today too.
@MainActor
struct KidCardState {
    let items: [UUID: TrackedItem]
    let live: LiveStatus
    /// The app in use now, else the last one used today.
    let appNow: TrackedItem?
    let lastUsed: Date?
    /// The last hour's use, or today's when the phone wasn't used in it.
    let recent: RecentUse
    /// The day's total, which the ring shows when no limit is for all apps.
    let total: Int
    /// What the kid's phone enforces now, as worked out from what has synced.
    let plan: EnforcementPlan
    let limits: (allApps: LimitMeter?, others: [LimitMeter])
    let selfApproved: Int
    let warnings: [HealthIssue]
    let battery: BatteryReading?
    let lowPowerMode: Bool
    let policy: Policy
    let mode: ModeNow?
    let next: UpNext?
    let now: Date

    init(kid: Kid, model: AppModel, now: Date) {
        self.now = now
        let today = DayKey(now)
        let (input, timeline) = model.timeline(kid: kid.id, day: today)
        let items = model.data.items(for: kid.id)
        let moves = model.data.categoryMoves
        let isListed = { (id: UUID) in items[id].map { !moves.isHidden($0, in: items) } ?? true }
        let policy = model.data.policy(for: kid.id, now: now)
        let live = LiveStatus.compute(timeline, input: input, now: now, isListed: isListed)
        self.items = items
        self.live = live
        self.policy = policy
        let latest = timeline.blocks.filter { isListed($0.itemID) }.max { $0.end < $1.end }
        appNow = (live.inUse ? live.probableItem : latest?.itemID).flatMap { items[$0] }
        lastUsed = live.lastActiveAt ?? model.data.lastFireAt[kid.id]

        let hour = DateInterval(start: now.addingTimeInterval(-3600), end: now)
        var blocks = timeline.blocks
        if hour.start < today.start() { blocks += model.timeline(kid: kid.id, day: today.adding(days: -1)).timeline.blocks }
        recent = RecentUse.forCard(blocks: blocks, lastUsed: lastUsed, dayStart: today.start(), now: now,
                                   counts: isListed)

        total = DayTotal(timeline, items: items, policy: policy,
                         mirrored: model.data.webMirrored(kid: kid.id, items: items, today: today)).minutes
        plan = AppDetailsData.parentPlan(model.data, kid: kid.id, items: items, policy: policy, now: now)
        limits = LimitMeter.forCard(policy: policy, plan: plan)
        selfApproved = model.data.grants.values.filter {
            $0.kidID == kid.id && $0.isSelfApproved && DayKey($0.at) == today
        }.count

        warnings = HealthEvaluator.cardWarnings(
            model.healthIssues(for: kid, now: now),
            waiting: model.delivery(for: kid.id, now: now).waiting(longerThan: AppModel.deliveryBadgeAfter, now: now))
        battery = model.battery(for: kid).flatMap { $0.isRecent(now: now) ? $0 : nil }
        lowPowerMode = model.data.heartbeats[kid.id]?.lowPowerMode == true
        mode = model.modeNow(kid: kid.id, now: now)
        next = UpNext.next(policy: policy, now: mode, at: now)
    }

    var inUseText: String {
        guard appNow != nil, let since = live.probableSince else { return "Now" }
        return "In use for \(Format.minutes(max(1, Int((now.timeIntervalSince(since) / 60).rounded()))))"
    }

    /// "14 min ago", "3 h ago", "yesterday", or "Not used yet" for a phone never seen used.
    var lastUsedText: String {
        guard let lastUsed else { return "Not used yet" }
        let minutes = max(1, Int(now.timeIntervalSince(lastUsed) / 60))
        if minutes < 60 { return "\(minutes) min ago" }
        return DayKey(lastUsed) == DayKey(now) ? "\(minutes / 60) h ago" : Format.relative(lastUsed)
    }
}

/// A card's title while the phone is in use: the app, "Probably <app>" from an old fetch, or "In use" with no app.
struct InUseTitle: View {
    let state: KidCardState

    var body: some View {
        if let app = state.appNow {
            HStack(spacing: 4) {
                if state.live.isStale { Text("Probably").layoutPriority(1) }
                ItemName(item: app, showIcon: false)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text("In use")
        }
    }
}

/// What's left today in a ring that fills as the all-apps limit is used, with a mark at its goal: green up to it, yellow
/// after. Without an all-apps limit, the day's total.
struct TodayRing: View {
    /// The all-apps limit.
    let limit: LimitMeter?
    /// The day's total, for no limit.
    let total: Int
    /// On a kid's page: smaller, with the limit inside rather than below.
    var isCompact = false
    /// An earlier day: what was used, not what's left.
    var isPast = false
    private var size: CGFloat { isCompact ? 98 : 128 }
    private var width: CGFloat { isCompact ? 10 : 12 }
    private var inset: CGFloat { (isCompact ? 3 : 4) + width / 2 }

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                Circle().inset(by: inset).stroke(Color(.systemFill), lineWidth: width)
                if let limit, limit.budget != nil { arcs(limit) }
                VStack(spacing: 0) {
                    Text(big).font(.title3.bold()).foregroundStyle(tint)
                    Text(small).font(isCompact ? .caption : .footnote).foregroundStyle(.secondary)
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, isCompact ? 16 : 22)
            }
            .frame(width: size, height: size)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            if !isCompact {
                Text(caption).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(width: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    @ViewBuilder private func arcs(_ limit: LimitMeter) -> some View {
        let used = limit.isUsedUp ? 1 : limit.fraction
        if let goal = limit.goalFraction {
            if limit.isPastGoal {
                arc(from: 0, to: used, .yellow)
                arc(from: 0, to: goal, .green, cap: .butt)
                arc(from: 0, to: 0.0001, .green)
            } else {
                arc(from: 0, to: used, .green)
            }
            mark(at: goal)
        } else {
            arc(from: 0, to: used, limit.isUsedUp ? .red : limit.fraction >= 0.85 ? .orange : .blue)
        }
    }

    @ViewBuilder private func arc(from: Double, to: Double, _ color: Color, cap: CGLineCap = .round) -> some View {
        if to > from {
            Circle().inset(by: inset).trim(from: from, to: to)
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: cap))
                .rotationEffect(.degrees(-90))
        }
    }

    private func mark(at goal: Double) -> some View {
        VStack {
            Capsule().fill(.primary).frame(width: 3, height: width + 6)
                .padding(2)
                .background(Color(.secondarySystemGroupedBackground), in: .capsule)
            Spacer()
        }
        .offset(y: -1)
        .rotationEffect(.degrees(360 * goal))
    }

    private var big: String {
        guard let limit else { return CardFormat.short(total) }
        guard !isPast, let left = limit.left else { return CardFormat.short(limit.used) }
        return left == 0 ? "Used up" : CardFormat.short(left)
    }

    private var small: String {
        guard isCompact || isPast else { return limit?.left.map { $0 == 0 ? "for today" : "left today" } ?? "used today" }
        guard let budget = limit?.budget else { return isPast ? "used" : "used today" }
        if isPast { return "of \(CardFormat.short(budget)) used" }
        return "of \(CardFormat.short(budget))\(limit?.left == 0 ? "" : " left")"
    }

    private var caption: String {
        guard let limit else { return "No daily limit" }
        return limit.budget.map { "\(CardFormat.short(limit.used)) of \(CardFormat.short($0))" } ?? "No limit today"
    }

    private var tint: Color {
        guard let limit, let left = limit.left else { return .primary }
        if left == 0 { return .red }
        if limit.goal != nil { return limit.isPastGoal ? CardColor.yellow : CardColor.green }
        return limit.fraction >= 0.85 ? CardColor.orange : .primary
    }

    private var spoken: String {
        let when = isPast ? "" : " today"
        guard let limit, let budget = limit.budget else {
            return "\(Format.minutes(limit?.used ?? total)) used\(when), \(limit == nil ? "no daily limit" : "no limit\(when)")"
        }
        return "\(Format.minutes(limit.used)) of \(Format.minutes(budget)) used\(when)"
            + (limit.goal.map { ", goal \(Format.minutes($0))" } ?? "")
    }
}

/// The bottom of a card, and a card of the kid's page: the policy in effect, what's next, and a button for each favorite policy, tinted while a parent
/// has applied one (PLAN.md "Overrides").
struct KidCardPolicies: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    let state: KidCardState
    /// Opens the kid's schedule, from the line above the buttons (on the kid's page).
    var openSchedule: (() -> Void)?
    @State private var applying: OverrideChoice?
    @State private var changing: PolicyOverride?
    /// How far above and below a favorite's button a tap still counts: 34 pt tall, it takes taps over 44.
    private static let buttonReach: CGFloat = 5

    var body: some View {
        let current = state.mode?.override
        let tint = (current.map { color(of: $0.policy) } ?? .blue).opacity(0.12)
        VStack(alignment: .leading, spacing: 8) {
            if let openSchedule {
                Button(action: openSchedule) { line(current: current).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the schedule")
            } else {
                line(current: current)
            }
            // The buttons' room for a finger is over the card's own padding.
            favorites(current: current).padding(.vertical, -Self.buttonReach)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { if openSchedule == nil { tint } }
        // On the kid's page it's a list's row, which can be taller than this without favorites.
        .listRowBackground(Color(.secondarySystemGroupedBackground).overlay { tint })
        .sheet(item: $applying) { OverrideSheet(kid: kid, choice: $0) }
        .confirmationDialog(changing.map { "\(model.familyPolicyName($0.policy)), \(OverrideLabel.until($0))" } ?? "",
                            isPresented: Binding { changing != nil } set: { if !$0 { changing = nil } },
                            titleVisibility: .visible, presenting: changing) { override in
            Button("Change…") {
                applying = OverrideChoice(policy: override.policy, name: model.familyPolicyName(override.policy), current: override)
            }
            Button("End now", role: .destructive) { Task { await model.endOverride(kid: kid.id) } }
        } message: { override in
            Text("Applied by \(override.by). Ending it puts \(kid.displayName) back on their schedule.")
        }
    }

    private func line(current: PolicyOverride?) -> some View {
        HStack(spacing: 8) {
            Label {
                Text("\(Text(name).fontWeight(.semibold))\(until.map { " " + $0 } ?? "")")
            } icon: {
                Image(systemName: state.policy.enabled ? "calendar" : "calendar.badge.exclamationmark")
            }
            .labelIconToTitleSpacing(6)
            .foregroundStyle(current.map { CardColor.readable(color(of: $0.policy)) } ?? .primary)
            .layoutPriority(1)
            Spacer(minLength: 0)
            if let next = state.next {
                Label(text(of: next), systemImage: next.kind == .policyStarts ? "calendar" : "moon")
                    .labelIconToTitleSpacing(4)
                    .foregroundStyle(.secondary)
            }
            if openSchedule != nil {
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
        }
        .font(.footnote)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    /// The family's favorites, and the policy that's on even if it isn't one any more. Two share the width; more scroll.
    @ViewBuilder private func favorites(current: PolicyOverride?) -> some View {
        let all = model.data.familyPolicies.favorites
        let shown = (current.flatMap { on in all.contains { $0.id == on.policy } ? nil : model.data.familyPolicies.all[on.policy] }
            .map { [$0] } ?? []) + all
        if shown.count > 2 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(shown) { button($0, current: current) } }
            }
        } else if !shown.isEmpty {
            HStack(spacing: 8) { ForEach(shown) { button($0, current: current).frame(maxWidth: .infinity) } }
        }
    }

    private func button(_ favorite: FamilyPolicy, current: PolicyOverride?) -> some View {
        let isOn = current?.policy == favorite.id
        let color = CardColor.readable(favorite.color?.color ?? (isOn ? .orange : .blue), darker: isOn ? 0.35 : 0.15)
        return Button {
            if isOn { changing = current } else {
                applying = OverrideChoice(policy: favorite.id, name: favorite.name, current: nil)
            }
        } label: {
            Label(favorite.name, systemImage: isOn ? "star.fill" : "star")
                .labelIconToTitleSpacing(6)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 14)
                // Only the largest text sizes need it.
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, minHeight: 34)
                .foregroundStyle(isOn ? Color(.systemBackground) : color)
                .background(isOn ? color : Color(.secondarySystemGroupedBackground), in: .capsule)
                .padding(.vertical, Self.buttonReach)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(model.editsBlocked)
        .opacity(model.editsBlocked ? 0.5 : 1)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var name: String {
        guard state.policy.enabled else { return "Screen Time rules are off" }
        if let override = state.mode?.override { return model.familyPolicyName(override.policy) }
        return state.mode?.name ?? Schedule.defaultModeName
    }

    private var until: String? {
        guard state.policy.enabled, let mode = state.mode else { return nil }
        if let override = mode.override {
            return override.end.map { "until \(CardFormat.time($0, now: state.now))" } ?? "until you end it"
        }
        return mode.inEffect.map { "until \(CardFormat.time($0.end, now: state.now))" }
    }

    private func color(of policy: UUID) -> Color { model.data.familyPolicies.all[policy]?.color?.color ?? .orange }

    /// "Bedtime 9 PM", or "Bedtime until 7 AM" while it's on.
    private func text(of next: UpNext) -> String {
        "\(next.name) \(next.kind == .downtimeEnds ? "until " : "")\(CardFormat.time(next.at, now: state.now))"
    }
}

/// How long ago a kid's phone was last heard from, as a circular arrow and a short time ("5:07", "11 h"), or "never".
struct LastHeardLabel: View {
    let at: Date?

    var body: some View {
        // The age counts up by the second even when nothing new arrives.
        TimelineView(.periodic(from: at ?? .now, by: 1)) { context in
            let age = at.map { HealthEvaluator.shortAge(since: $0, now: context.date) }
            HStack(spacing: 2) {
                Image(systemName: "arrow.clockwise")
                Text(age ?? "never").monospacedDigit()
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(age.map { "Heard from \($0) ago" } ?? "Never heard from")
        }
        .fixedSize()
    }
}

/// A kid phone's charge as iOS's status bar draws it: yellow in Low Power Mode, red when low.
struct CardBattery: View {
    let reading: BatteryReading
    let lowPowerMode: Bool

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 1) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(lowPowerMode ? Color.yellow : reading.isLow ? .red : Color(.systemGray))
                    .frame(width: max(2.5, 18 * min(1, max(0, reading.level))), height: 8)
                    .frame(width: 18, alignment: .leading)
                    .padding(2)
                    .overlay { RoundedRectangle(cornerRadius: 3.5).strokeBorder(Color(.systemGray2), lineWidth: 1) }
                Capsule().fill(Color(.systemGray2)).frame(width: 1.5, height: 4)
            }
            Text(Format.battery(reading.level))
                .monospacedDigit()
                .fontWeight(reading.isLow ? .semibold : .regular)
                .foregroundStyle(reading.isLow ? .red : .secondary)
        }
        .font(.footnote)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(Format.battery(reading.level))\(lowPowerMode ? ", Low Power Mode" : "")")
    }
}

/// The system's colors, darkened on a light card enough to read as text.
enum CardColor {
    static let green = readable(.green)
    static let orange = readable(.orange)
    static let yellow = readable(.yellow)

    static func readable(_ color: Color, darker: Double = 0.35) -> Color {
        let system = UIColor(color)
        let dark = UIColor(color.mix(with: .black, by: darker))
        return Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? system.resolvedColor(with: traits) : dark.resolvedColor(with: traits)
        })
    }
}

enum CardFormat {
    /// "1h 52m", "3h" or "38m", for the ring.
    static func short(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest)m" }
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }

    /// "9 PM", "8:30 PM", or "Tue 9 AM" when it's more than a day off.
    static func time(_ date: Date, now: Date) -> String {
        let usesHalves = [.oneToTwelve, .zeroToEleven].contains(Locale.current.hourCycle)
        let onTheHour = Calendar.current.component(.minute, from: date) == 0
        let time = usesHalves && onTheHour ? date.formatted(.dateTime.hour()) : Format.time(date)
        guard date.timeIntervalSince(now) > 24 * 3600 else { return time }
        return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }
}
