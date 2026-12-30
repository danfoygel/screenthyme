import BugFilerUI
import SwiftUI
import ThymeCore

/// A kid's schedule (PLAN.md "Schedule and modes"): the scheduled policy in effect now, Default's policy (outside every
/// scheduled policy), then their scheduled policies (modes in the code) in order (the higher wins where times overlap),
/// each with a sheet of its own (`ModeEditor`). Edits a draft of the kid's policy, saved like the Screen Time screen's
/// (Face ID, permanent or for some days, change history).
struct ScheduleView: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    @State private var draft: Policy?
    /// The kid's stored policy when the draft began, so a save fetched from another parent meanwhile isn't undone.
    @State private var draftBase: Policy?
    @State private var editingMode: ScheduleMode?
    /// Reordering the modes (the list's edit mode, with only the move handles).
    @State private var editMode: EditMode = .inactive

    var body: some View {
        let stored = model.data.policy(for: kid.id)
        let policy = draft ?? stored
        let modes = policy.schedule.modes
        Form {
            RebuildingNotice()
            if let now = model.modeNow(kid: kid.id) {
                Section { WalkthroughRows("schedule.now") {
                    ModeLabel(now: now, policies: model.data.familyPolicies.all, placeName: model.placeName)
                    if let id = now.policy, model.data.familyPolicies.all[id]?.isDeleted == false {
                        NavigationLink { FamilyPolicyView(id: id) } label: {
                            LabeledContent("Policy", value: model.familyPolicyName(id))
                        }
                    }
                } } header: {
                    Text("Now").walkthroughScrollAnchor("schedule.now")
                } footer: {
                    Text(model.tracksLocation(kid.id) ? "By the saved schedule and where \(kid.displayName)'s phone was last seen."
                         : "\(kid.displayName)'s phone doesn't share where it is, so scheduled policies with a place aren't in effect.")
                }
            }
            Section {
                FamilyPolicyPicker(selection: Binding(
                    get: { policy.schedule.defaultPolicy },
                    set: { chosen in update(draft ?? stored) { $0.schedule.defaultPolicy = chosen } }
                ), policies: model.data.familyPolicies.listed, policyName: model.familyPolicyName)
                    .walkthroughTarget("schedule.default")
            } header: {
                Text(Schedule.defaultModeName)
            } footer: {
                Text(model.data.familyPolicies.listed.isEmpty ? "Add the family's policies in Settings › Policies first."
                     : "The policy \(kid.displayName) follows outside every scheduled policy, from the family's policies in Settings › Policies. \(kid.displayName)'s phone enforces it whenever no scheduled policy is in effect.")
            }
            .disabled(model.editsBlocked)
            Section {
                ForEach(modes) { mode in
                    Button { editingMode = mode } label: {
                        ModeRow(mode: mode, placeName: model.placeName, policyName: model.familyPolicyName)
                            .walkthroughArea("schedule.modes")
                    }
                    .foregroundStyle(.primary)
                }
                .onDelete { offsets in update(policy) { $0.schedule.modes.remove(atOffsets: offsets) } }
                .onMove { from, to in update(policy) { $0.schedule.modes.move(fromOffsets: from, toOffset: to) } }
                .deleteDisabled(editMode.isEditing)
                Button("Add scheduled policy") { editingMode = ScheduleMode(name: "") }
                    .walkthroughArea("schedule.modes")
            } header: {
                Text("Scheduled policies").walkthroughScrollAnchor("schedule.modes")
            } footer: {
                Text("A scheduled policy is in effect at its times, and only at its place if it has one. Where times overlap, the higher one wins. Outside them all, \(kid.displayName) is in \(Schedule.defaultModeName), with its policy above. \(kid.displayName)'s phone enforces the policy of the one in effect: its utilization, and its prohibited categories, which only Always Allowed apps get past.")
            }
            .disabled(model.editsBlocked)
            Section {
                NavigationLink { PolicyHistoryView(kid: kid) } label: {
                    Label("Change history", systemImage: "clock.arrow.circlepath")
                }
                .walkthroughTarget("schedule.history")
            }
        }
        // Editing is blocked section by section (`.disabled(model.editsBlocked)` above), not on the whole Form: a disabled
        // Form can't scroll, and a draft started from a mirror being re-fetched would replace the kid's policy when saved.
        .navigationTitle("Schedule")
        .walkthrough(Walkthroughs.schedule(hasNow: model.modeNow(kid: kid.id) != nil), help: .schedule)
        .bugButton()
        .toolbar {
            // Unsaved changes show Save (below); without them, Reorder, which only moves modes. It stays (as Done) through the moves made in it.
            if modes.count > 1 && (!hasUnsavedChanges || editMode.isEditing) {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    } label: {
                        Text(editMode.isEditing ? "Done" : "Reorder")
                    }
                    // Done stays usable: a sync that starts mid-reorder mustn't strand the list in edit mode.
                    .disabled(model.editsBlocked && !editMode.isEditing)
                }
            }
        }
        .environment(\.editMode, $editMode)
        .modifier(PolicyDraftToolbar(kid: kid, stored: stored, draft: $draft, draftBase: draftBase,
                                       familyEdits: .constant([])))
        .sheet(item: $editingMode) { mode in
            ModeEditor(mode: mode, isNew: !modes.contains { $0.id == mode.id }, places: model.data.places,
                       policies: model.data.familyPolicies.listed, policyName: model.familyPolicyName) { saved in
                update(draft ?? policy) { policy in
                    if let index = policy.schedule.modes.firstIndex(where: { $0.id == saved.id }) {
                        policy.schedule.modes[index] = saved
                    } else {
                        policy.schedule.modes.append(saved)
                    }
                }
            }
        }
    }

    /// Whether the draft differs from the stored policy, as the Save button decides it.
    private var hasUnsavedChanges: Bool {
        let stored = model.data.policy(for: kid.id)
        return draft.map { $0.keepingCategories(of: stored) != stored } ?? false
    }

    private func update(_ policy: Policy, _ change: (inout Policy) -> Void) {
        if draft == nil { draftBase = model.data.storedPolicy(for: kid.id) }
        var policy = policy
        change(&policy)
        draft = policy
    }
}

/// A mode's name, its times, one a line, where it applies and its policy.
struct ModeRow: View {
    let mode: ScheduleMode
    let placeName: (UUID) -> String
    let policyName: (UUID) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(mode.name)
            if mode.times.isEmpty {
                Text("Never scheduled").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(mode.times) { time in
                Text(Format.modeTime(time)).font(.caption).foregroundStyle(.secondary)
            }
            let notes = (mode.geofence.map { [$0.text(name: placeName($0.place)).capitalizedFirstLetter] } ?? [])
                + (mode.policy.map { [policyName($0)] } ?? [])
            if !notes.isEmpty {
                Text(notes.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// One mode: its name, its times, where it applies and its family policy.
struct ModeEditor: View {
    enum Area: Hashable { case anywhere, at, near }

    @Environment(\.dismiss) private var dismiss
    @State private var mode: ScheduleMode
    @State private var area: Area
    @State private var place: UUID?
    @State private var miles: Double
    /// A time just added, opened at once.
    @State private var newTime: UUID?
    let isNew: Bool
    let places: [Place]
    /// The family's policies, by name (`FamilyPolicies.listed`).
    let policies: [FamilyPolicy]
    let policyName: (UUID) -> String
    let onSave: (ScheduleMode) -> Void

    init(mode: ScheduleMode, isNew: Bool, places: [Place], policies: [FamilyPolicy],
         policyName: @escaping (UUID) -> String, onSave: @escaping (ScheduleMode) -> Void) {
        _mode = State(initialValue: mode)
        _area = State(initialValue: mode.geofence.map { $0.miles == nil ? .at : .near } ?? .anywhere)
        _place = State(initialValue: mode.geofence?.place)
        _miles = State(initialValue: mode.geofence?.miles ?? 1)
        self.isNew = isNew
        self.places = places
        self.policies = policies
        self.policyName = policyName
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $mode.name).walkthroughTarget("mode.name")
                Section {
                    ForEach($mode.times) { $time in
                        NavigationLink { ModeTimeEditor(time: $time) } label: {
                            Text(Format.modeTime(time)).walkthroughArea("mode.times")
                        }
                    }
                    .onDelete { mode.times.remove(atOffsets: $0) }
                    Button("Add a time") {
                        let time = ModeTime(startMinute: 15 * 60, endMinute: 17 * 60)
                        mode.times.append(time)
                        newTime = time.id
                    }
                    .walkthroughArea("mode.times")
                } header: {
                    Text("Times").walkthroughScrollAnchor("mode.times")
                } footer: {
                    Text("Each time has its days. Skiing might be Friday afternoon and Saturday and Sunday all day: two times. A time past midnight belongs to the day it starts.")
                }
                Section { WalkthroughRows("mode.where") {
                    Picker("Applies", selection: $area) {
                        Text("Anywhere").tag(Area.anywhere)
                        Text("At a place").tag(Area.at)
                        Text("Near a place").tag(Area.near)
                    }
                    if area != .anywhere {
                        Picker("Place", selection: $place) {
                            Text("Choose…").tag(UUID?.none)
                            ForEach(places) { Text($0.name).tag(Optional($0.id)) }
                            if let place, !places.contains(where: { $0.id == place }) {
                                Text("A removed place").tag(Optional(place))
                            }
                        }
                    }
                    if area == .near {
                        Picker("Within", selection: $miles) {
                            ForEach(ModeGeofence.mileChoices, id: \.self) { Text(ModeGeofence.miles($0)).tag($0) }
                        }
                    }
                } } header: {
                    Text("Where").walkthroughScrollAnchor("mode.where")
                } footer: {
                    Text(whereFooter)
                }
                Section {
                    FamilyPolicyPicker(selection: $mode.policy, policies: policies, policyName: policyName)
                        .walkthroughTarget("mode.policy")
                } header: {
                    Text("Policy")
                } footer: {
                    Text(policies.isEmpty ? "Add the family's policies in Settings › Policies first."
                         : "Which categories are allowed, and how much of the time the phone can be used, while this scheduled policy is in effect, from the family's policies in Settings › Policies.")
                }
            }
            .navigationTitle(isNew ? "New scheduled policy" : mode.name)
            // Large: an inline title fits only a few letters beside the sheet's buttons.
            .navigationBarTitleDisplayMode(.large)
            .walkthrough(Walkthroughs.modeEditor, help: .modeEditor(isNew: isNew))
            .bugButton()
            .navigationDestination(item: $newTime) { id in
                if let index = mode.times.firstIndex(where: { $0.id == id }) {
                    ModeTimeEditor(time: $mode.times[index])
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        var saved = mode
                        saved.name = mode.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        saved.times.removeAll(where: \.isEmpty)
                        saved.geofence = switch area {
                        case .anywhere: nil
                        case .at: place.map { ModeGeofence(place: $0) }
                        case .near: place.map { ModeGeofence(place: $0, miles: miles) }
                        }
                        onSave(saved)
                        dismiss()
                    }
                    .disabled(mode.name.trimmingCharacters(in: .whitespaces).isEmpty || (area != .anywhere && place == nil))
                }
            }
        }
    }

    private var whereFooter: String {
        switch area {
        case .anywhere: "It's in effect at its times wherever the phone is."
        case .at: places.isEmpty ? "Add places in Wife360 › Places first."
            : "Only while the phone is inside the place's own fence, as set in Wife360 › Places."
        case .near: places.isEmpty ? "Add places in Wife360 › Places first."
            : "Only while the phone is within this distance of the place."
        }
    }
}

/// One of the family's policies, or none: a mode's, or Default's. A policy since deleted stays listed, named as such.
struct FamilyPolicyPicker: View {
    @Binding var selection: UUID?
    /// The family's policies, by name (`FamilyPolicies.listed`).
    let policies: [FamilyPolicy]
    let policyName: (UUID) -> String

    var body: some View {
        Picker("Policy", selection: $selection) {
            Text("None").tag(UUID?.none)
            ForEach(policies) { Text($0.name).tag(Optional($0.id)) }
            if let selection, !policies.contains(where: { $0.id == selection }) {
                Text(policyName(selection)).tag(Optional(selection))
            }
        }
    }
}

/// When a mode is scheduled: its days, and when it starts and ends.
struct ModeTimeEditor: View {
    @Binding var time: ModeTime

    var body: some View {
        Form {
            WalkthroughRows("modeTime.times") {
                MinutePicker(title: "From", minute: $time.startMinute).walkthroughScrollAnchor("modeTime.times")
                MinutePicker(title: "Until", minute: $time.endMinute)
            }
            Section { WalkthroughRows("modeTime.days") {
                WeekdayToggles(weekdays: $time.weekdays)
            } } header: {
                Text("Days").walkthroughScrollAnchor("modeTime.days")
            } footer: {
                Text(time.isEmpty ? "From and Until are the same: this time never comes, and is dropped."
                     : "None selected means every day. A time past midnight belongs to the day it starts.")
            }
        }
        .navigationTitle("Time")
        .navigationBarTitleDisplayMode(.inline)
        .walkthrough(Walkthroughs.modeTime, help: .modeTime)
        .bugButton()
    }
}

/// The day's modes on a kid's page: each time a mode is scheduled that day, with where it applies, whether one with a
/// geofence applied (the kid's phone was there), and on today the one the kid is in now. Links to the kid's Schedule.
struct DayScheduleSection: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    let day: DayKey

    var body: some View {
        let schedule = model.data.policy(on: day, kid: kid.id).schedule
        let slots = schedule.slots(on: day.start())
        let isToday = day == DayKey(Date())
        let now = isToday ? model.modeNow(kid: kid.id) : nil
        // Only where it could have not applied for where the phone was: a mode everywhere always applies (unless a
        // higher one did), which the row's place line doesn't suggest otherwise.
        let applications = model.applications(of: slots.filter { $0.mode.geofence != nil }, schedule: schedule,
                                              kid: kid.id)
        Section { WalkthroughRows("kidDay.schedule") {
            if schedule.modes.isEmpty {
                NavigationLink("Set up scheduled policies") { ScheduleView(kid: kid) }
            } else {
                if slots.isEmpty {
                    Text("No scheduled policies \(isToday ? "today" : "this day")").foregroundStyle(.secondary)
                }
                ForEach(slots, id: \.self) { slot in
                    let current = now?.inEffect.map { $0.mode.id == slot.mode.id && $0.start == slot.start } ?? false
                    let application = applications[slot]
                    let dimmed = application?.didntApply ?? false
                    LabeledContent {
                        Text("\(Format.time(slot.start)) – \(Format.time(slot.end))").monospacedDigit()
                            .foregroundStyle(dimmed ? HierarchicalShapeStyle.tertiary : .secondary)
                    } label: {
                        HStack(spacing: 6) {
                            Text(slot.mode.name).foregroundStyle(dimmed ? HierarchicalShapeStyle.secondary : .primary)
                            if current {
                                Text("Now").font(.caption2.bold()).foregroundStyle(.white)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Color.accentColor, in: Capsule())
                            }
                        }
                        let notes = (slot.mode.geofence.map { [$0.text(name: model.placeName($0.place)).capitalizedFirstLetter] } ?? [])
                            + (slot.mode.policy.map { [model.familyPolicyName($0)] } ?? [])
                        if !notes.isEmpty { Text(notes.joined(separator: " · ")) }
                        if let application, let line = SlotApplicationLine(application: application, slot: slot,
                                                                           placeName: model.placeName) {
                            line
                        }
                    }
                }
                NavigationLink { ScheduleView(kid: kid) } label: {
                    LabeledContent("Schedule", value: now.map { "Now: \($0.name)" } ?? "")
                }
            }
        } } header: {
            Text("Schedule").walkthroughScrollAnchor("kidDay.schedule")
        } footer: {
            if let now, !now.elsewhere.isEmpty {
                Text(now.elsewhere.map { ModeLabel.elsewhere($0, placeName: model.placeName) }.joined(separator: ". ") + ".")
            }
        }
    }
}

/// Whether a slot with a geofence applied, under its place on the kid's day page: "Applied", "Applied 9:05 AM – 3:30
/// PM", or "Didn't apply: not at School" and the like. Nothing before it begins.
struct SlotApplicationLine: View {
    let icon: String
    let color: Color
    let text: String

    init?(application: SlotApplication, slot: ScheduledMode, placeName: (UUID) -> String) {
        let ongoing = application.isOngoing
        let didnt = ongoing ? "Hasn't applied" : "Didn't apply"
        switch application.verdict {
        case .notStarted:
            return nil
        case .applied:
            (icon, color, text) = ("checkmark.circle.fill", .green, ongoing ? "Applied so far" : "Applied")
        case .partly:
            (icon, color) = ("circle.lefthalf.filled", .orange)
            text = "Applied " + Self.times(application)
        case let .didNotApply(reason):
            (icon, color) = ("xmark.circle", .secondary)
            switch reason {
            case .elsewhere:
                let fence = slot.mode.geofence.map { "not " + $0.text(name: placeName($0.place)) } ?? "not where it applies"
                text = "\(didnt): \(fence)"
            case let .outranked(mode):
                text = "\(didnt): \(mode.name) \(ongoing ? "is" : "was") in effect"
            case let .overridden(override):
                text = "\(didnt): \(override.name) \(ongoing ? "is" : "was") applied in its place"
            }
        case .locationUnknown:
            (icon, color) = ("questionmark.circle", .secondary)
            text = "\(didnt): where the phone was isn't known"
        }
    }

    /// "9:05 AM – 3:30 PM", "8:30 AM – 1:00 PM, 2:00 PM – now"; past three, the rest as "and 2 more".
    static func times(_ application: SlotApplication) -> String {
        let intervals = application.applied
        let shown = intervals.prefix(3).map { interval in
            let end = application.isOngoing && interval.end == application.until ? "now" : Format.time(interval.end)
            return "\(Format.time(interval.start)) – \(end)"
        }.joined(separator: ", ")
        return intervals.count > 3 ? "\(shown) and \(intervals.count - 3) more" : shown
    }

    var body: some View {
        Text("\(Text(Image(systemName: icon)).foregroundStyle(color)) \(text)")
    }
}

extension SlotApplication {
    /// Never in effect: the row is dimmed.
    var didntApply: Bool {
        switch verdict {
        case .didNotApply, .locationUnknown: true
        case .notStarted, .applied, .partly: false
        }
    }
}

extension String {
    /// "at Home" → "At Home".
    var capitalizedFirstLetter: String { prefix(1).uppercased() + dropFirst() }
}
