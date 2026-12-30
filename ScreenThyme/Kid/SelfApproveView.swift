import BugFilerUI
import SwiftUI
import ThymeCore

/// The kid approves their own request for more time, when no parent can answer (PLAN.md §15.11): for what they asked,
/// with a reason. The parents are alerted at once, and their phones mark it everywhere it shows.
struct SelfApproveView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: TimeRequest
    var approved: (TimeGrant) -> Void = { _ in }
    @State private var reason = ""
    @State private var confirming = false
    @State private var answered = false
    @State private var notAllowed = false

    var body: some View {
        let context = ShieldContext()
        let items = Dictionary(context.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let name = request.itemID.flatMap { items[$0] }.flatMap { AppCatalog.shared.name(of: $0, in: items) }
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            Form {
                Section { WalkthroughRows("selfApprove.when") {
                    Label("Emergencies only", systemImage: "exclamationmark.octagon.fill")
                        .font(.headline)
                        .foregroundStyle(.red)
                        .walkthroughScrollAnchor("selfApprove.when")
                    Text("Use this only if you really need this right now and no parent can answer: they don't pick up or text back, or there's no signal to reach them.")
                    Text("Being bored, wanting to keep playing, or thinking they'd say no is **not** an emergency. Neither is not wanting to wait.")
                    Text("Your parents get an alert right away. Their phones mark it as self-approved, with your reason, in their alerts, change history and this app's details, and they can see everything you use with this time. Expect to explain it.")
                } }
                .listRowBackground(Color.red.opacity(0.08))
                WalkthroughSection("You'd be approving", "selfApprove.request") {
                    Text(context.describe(request, name: name))
                }
                Section {
                    TextField("Why can't this wait for a parent?", text: $reason, axis: .vertical)
                        .lineLimit(2...5)
                        .walkthroughTarget("selfApprove.reason")
                } header: {
                    Text("Your reason")
                } footer: {
                    Text("Required. Your parents will read it.")
                }
                Section {
                    Button("Approve it myself", role: .destructive) { confirming = true }
                        .disabled(reason.count < TimeGrant.minimumSelfApprovalReason)
                        .walkthroughTarget("selfApprove.approve")
                }
            }
            .navigationTitle("Approve it yourself")
            .walkthrough(Walkthroughs.selfApprove, help: .selfApprove)
            .bugButton()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .alert("Is this really an emergency?", isPresented: $confirming) {
                Button("Yes, approve it", role: .destructive) { approve(name: name, reason: reason) }
                Button("No, wait for a parent", role: .cancel) {}
            } message: {
                Text("Your parents will be told now that you approved it yourself, and why.")
            }
            .alert("Not yet", isPresented: $notAllowed) {
                Button("OK") { dismiss() }
            } message: {
                Text("Your parents' settings don't let you approve this yourself right now.")
            }
            .alert("Already answered", isPresented: $answered) {
                Button("OK") { dismiss() }
            } message: {
                Text("A parent already answered this request.")
            }
        }
    }

    private func approve(name: String?, reason: String) {
        let request = request
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                ShieldContext().selfApprove(request, name: name, because: reason)
            }.value
            let grant: TimeGrant
            switch outcome {
            case let .approved(given): grant = given
            case .answered: answered = true; return
            case .notAllowed: notAllowed = true; return
            }
            model.nearby.sendUpdates()
            approved(grant)
            dismiss()
            await model.flush()
        }
    }
}

/// Offered under a request that's waiting for an answer, when the parents allow self-approval: a countdown while
/// they have time to answer first, then the button.
struct SelfApproveButton: View {
    let request: TimeRequest
    let action: () -> Void

    var body: some View {
        if SelfApprovalRule.onThisPhone.availability(for: request, at: .distantFuture) != .never {
            Section {
                SelfApproveCountdown(request: request) {
                    Button("Approve it myself\u{2026}", role: .destructive, action: action)
                }
            } header: {
                Text("Can't reach a parent?")
            } footer: {
                Text("Emergencies only. Your parents are alerted right away.")
            }
        }
    }
}

/// Under a waiting request in a list: its own row, so its sheet isn't spread over the section's rows.
struct SelfApproveRow: View {
    let request: TimeRequest
    var done: () -> Void = {}
    @State private var approving = false

    var body: some View {
        if SelfApprovalRule.onThisPhone.availability(for: request, at: .distantFuture) != .never {
            SelfApproveCountdown(request: request) {
                Button("Can't reach a parent? Approve it myself\u{2026}", role: .destructive) { approving = true }
            }
            .font(.subheadline)
            .sheet(isPresented: $approving, onDismiss: done) { SelfApproveView(request: request) }
        }
    }
}

/// While the parents' wait runs (`SelfApprovalRule.waitMinutes`), how long is left; then `open`. Reads the policy
/// every second, so a parent's change reaches it as soon as the phone has it.
struct SelfApproveCountdown<Open: View>: View {
    let request: TimeRequest
    @ViewBuilder let open: () -> Open

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let rule = SelfApprovalRule.onThisPhone
            switch rule.availability(for: request, at: context.date) {
            case .now:
                open()
            case let .after(opens):
                let left = max(0, opens.timeIntervalSince(context.date).rounded(.up))
                let total = max(1, opens.timeIntervalSince(request.at))
                VStack(alignment: .leading, spacing: 6) {
                    Label("You can approve it yourself in \(Self.format(left)) if no parent answers",
                          systemImage: "timer")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    ProgressView(value: min(1, max(0, 1 - left / total)))
                }
            case .never:
                Text("Your parents turned self-approval off.").foregroundStyle(.secondary)
            }
        }
    }

    /// "4:05", or "1:04:05" from an hour.
    static func format(_ seconds: TimeInterval) -> String {
        let duration = Duration.seconds(seconds)
        return duration.formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

extension SelfApprovalRule {
    /// As the parents set it in this kid's policy; off when the phone has no policy it can read, so a missing or
    /// broken file never lets the kid approve what the parents may have turned off.
    static var onThisPhone: SelfApprovalRule { AppGroup.loadPolicy()?.selfApproval ?? SelfApprovalRule(enabled: false) }
}

extension ShieldContext {
    enum SelfApprovalOutcome: Sendable {
        case approved(TimeGrant)
        /// A parent's answer got there first.
        case answered
        /// The parents turned self-approval off, or their wait isn't over.
        case notAllowed
    }

    /// Applies the kid's own approval of `request` now and queues it, with an alert, for the parents (PLAN.md §15.11),
    /// when the parents allow it now (`SelfApprovalRule`) and no answer got there first.
    func selfApprove(_ request: TimeRequest, name: String?, because reason: String) -> SelfApprovalOutcome {
        let now = Date()
        guard let kid = config.kid,
              let rule = policy?.selfApproval,  // no policy it can read: not allowed (`onThisPhone`)
              rule.availability(for: request, at: now) == .now else { return .notAllowed }
        let grant = TimeGrant.selfApproved(request, by: kid.displayName, because: reason, at: now)
        guard Enforcer.apply(grant, now: grant.at) else { return .answered }
        let alert = AlertRecord(kidID: kid.id, ruleID: nil, itemID: request.itemID, at: grant.at,
                                title: "\u{26A0}\u{FE0F} \(kid.displayName) self-approved more time",
                                body: "No parent answered. \(describe(request, name: name)) Why: \u{201C}\(reason)\u{201D}")
        do {
            try AppGroup.selfGrants.append(contentsOf: [grant])
            try AppGroup.outbox.append(contentsOf: [alert])
        } catch {
            try? AppGroup.journal.append(.note("self-approval not queued: \(error)"))
        }
        return .approved(grant)
    }
}
