import BugFilerUI
import SwiftUI
import ThymeCore

/// Favorite policies on a kid's page (PLAN.md "Overrides"; their card has its own, `KidCardPolicies`): a button for each of the family's favorites, which applies
/// it to the kid for a while in place of the schedule, in its own color (`FamilyPolicy.color`), and the override on now,
/// with Change and End now. Only for today.
/// The list presents the sheet (`OverrideSheet`): on this Section, SwiftUI would give each row its own, and they'd close
/// each other's.
struct FavoritePoliciesSection: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    /// The favorite tapped, or the override to change: the list's sheet.
    @Binding var applying: OverrideChoice?
    @State private var confirmingEnd = false

    var body: some View {
        let favorites = model.data.familyPolicies.favorites
        let policy = model.data.policy(for: kid.id)
        // One whose policy was deleted is over: the kid's phone follows the schedule again.
        let current = policy.schedule.override(at: Date(), policies: model.data.familyPolicies.all)
        if !favorites.isEmpty || current != nil {
            Section {
                if let current {
                    OverrideLabel(override: current, name: model.familyPolicyName(current.policy),
                                  color: model.data.familyPolicies.all[current.policy]?.color)
                    HStack {
                        Button("Change…") {
                            applying = OverrideChoice(policy: current.policy, name: model.familyPolicyName(current.policy),
                                                      current: current)
                        }
                        Spacer()
                        Button("End now", role: .destructive) { confirmingEnd = true }
                            .confirmationDialog("End \(model.familyPolicyName(current.policy)) now?",
                                                isPresented: $confirmingEnd, titleVisibility: .visible) {
                                Button("End now", role: .destructive) { Task { await model.endOverride(kid: kid.id) } }
                            } message: {
                                Text("\(kid.displayName) goes back to their schedule.")
                            }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.editsBlocked)
                }
                if !favorites.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(favorites) { favorite in
                                let isOn = current?.policy == favorite.id
                                let button = Button {
                                    applying = OverrideChoice(policy: favorite.id, name: favorite.name,
                                                              current: isOn ? current : nil)
                                } label: {
                                    Label(favorite.name, systemImage: isOn ? "star.fill" : "star")
                                }
                                .tint(favorite.color?.color ?? .accentColor)
                                // The one on now is filled in.
                                if isOn {
                                    button.buttonStyle(.borderedProminent).accessibilityAddTraits(.isSelected)
                                } else {
                                    button.buttonStyle(.bordered)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .disabled(model.editsBlocked)
                }
            } header: {
                Text("Favorite policies")
            } footer: {
                Text(footer(policy: policy, current: current))
            }
        }
    }

    private func footer(policy: Policy, current: PolicyOverride?) -> String {
        let off = policy.enabled ? "" : " \(kid.displayName)'s Screen Time rules are off, so nothing is enforced until they're on."
        guard current == nil else {
            return "\(kid.displayName)'s phone enforces this policy in place of their schedule. Tap another favorite to apply it instead." + off
        }
        return "Apply one for a while in place of \(kid.displayName)'s schedule. Star the family's policies in Settings › Policies to add them here." + off
    }
}

/// A favorite to apply, or the override on now to change.
struct OverrideChoice: Identifiable {
    let policy: UUID
    let name: String
    /// The override on now, when it's this policy's: the sheet changes its end.
    let current: PolicyOverride?
    var id: UUID { policy }
}

/// How long to apply a favorite policy (or, for the one on now, when it ends instead): for some time from now, until a
/// time, or until a parent ends it.
struct OverrideSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let kid: Kid
    let choice: OverrideChoice
    @State private var kind: Kind
    @State private var minutes = 120
    @State private var until: Date
    @State private var saving = false

    enum Kind: Hashable { case minutes, until, indefinitely }

    init(kid: Kid, choice: OverrideChoice) {
        self.kid = kid
        self.choice = choice
        let now = Date()
        // A change starts from the end it has; a new one from two hours on, to the half hour.
        let end = choice.current?.end ?? Self.roundedUp(now.addingTimeInterval(2 * 3600))
        _until = State(initialValue: end)
        _kind = State(initialValue: choice.current == nil ? .minutes : choice.current?.end == nil ? .indefinitely : .until)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("How long", selection: $kind) {
                        Text("For").tag(Kind.minutes)
                        Text("Until").tag(Kind.until)
                        Text("Until I end it").tag(Kind.indefinitely)
                    }
                    .pickerStyle(.segmented)
                    switch kind {
                    case .minutes:
                        Picker("For", selection: $minutes) {
                            ForEach(PolicyOverride.Length.minuteChoices, id: \.self) {
                                Text(PolicyOverride.Length.minutesText($0)).tag($0)
                            }
                        }
                    case .until:
                        DatePicker("Until", selection: $until, displayedComponents: .hourAndMinute)
                    case .indefinitely:
                        EmptyView()
                    }
                } footer: {
                    Text(footer)
                }
            }
            .navigationTitle(choice.current == nil ? "Apply \(choice.name)" : "Change \(choice.name)")
            .navigationBarTitleDisplayMode(.inline)
            .bugButton(help: .policyOverride)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(choice.current == nil ? "Apply" : "Save") {
                        saving = true
                        Task {
                            let saved = choice.current == nil
                                ? await model.applyOverride(choice.policy, length: length, kid: kid.id)
                                : await model.changeOverride(length: length, kid: kid.id)
                            saving = false
                            if saved { dismiss() }
                        }
                    }
                    .disabled(saving || model.editsBlocked)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var length: PolicyOverride.Length {
        switch kind {
        case .minutes: return .minutes(minutes)
        case .until:
            let parts = Calendar.current.dateComponents([.hour, .minute], from: until)
            return .until(minuteOfDay: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        case .indefinitely: return .indefinitely
        }
    }

    private var footer: String {
        let end = length.end(from: Date()).map { end in
            Calendar.current.isDateInToday(end) ? "Ends at \(Format.time(end))."
                : "Ends \(end.formatted(.dateTime.weekday(.wide))) at \(Format.time(end))."
        } ?? "On until a parent ends it."
        return "\(end) Until then \(kid.displayName)'s phone enforces \(choice.name) in place of their schedule: its "
            + "utilization and prohibited categories, offline too. \(kid.displayName) can't end it; a parent can, or "
            + "change when it ends, from the Kids screen or \(kid.displayName)'s page."
    }

    /// The next half hour at or after `date`.
    private static func roundedUp(_ date: Date) -> Date {
        let calendar = Calendar.current
        let minute = calendar.component(.minute, from: date)
        let add = minute == 0 || minute == 30 ? 0 : (minute < 30 ? 30 - minute : 60 - minute)
        let rounded = calendar.date(byAdding: .minute, value: add, to: date)!
        return calendar.date(bySetting: .second, value: 0, of: rounded) ?? rounded
    }
}

/// Applying, changing and ending a kid's override (PLAN.md "Overrides"): saved in the kid's policy like any change to
/// it, after Face ID, with a change history entry.
extension AppModel {
    /// Applies favorite family policy `policy` to `kid` in place of the schedule, from now for `length`. False when
    /// nothing was saved.
    @discardableResult
    func applyOverride(_ policy: UUID, length: PolicyOverride.Length, kid: UUID) async -> Bool {
        let now = Date()
        var updated = data.policy(for: kid, now: now)
        updated.schedule.override = PolicyOverride(policy: policy, name: data.familyPolicies.all[policy]?.name ?? "A policy",
                                                   start: now, end: length.end(from: now), by: senderName)
        return await save(updated)
    }

    /// Gives the kid's override on now a new end, counted from now. False when nothing was saved.
    @discardableResult
    func changeOverride(length: PolicyOverride.Length, kid: UUID) async -> Bool {
        let now = Date()
        var updated = data.policy(for: kid, now: now)
        guard var override = updated.schedule.override(at: now) else {
            message = "It has already ended."
            return false
        }
        override.end = length.end(from: now)
        override.by = senderName
        if let name = data.familyPolicies.all[override.policy]?.name { override.name = name }
        updated.schedule.override = override
        return await save(updated)
    }

    /// Ends the kid's override: back to the schedule. False when nothing was saved.
    @discardableResult
    func endOverride(kid: UUID) async -> Bool {
        var updated = data.policy(for: kid)
        guard updated.schedule.override != nil else { return false }
        updated.schedule.override = nil
        return await save(updated)
    }
}
