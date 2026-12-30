import BugFilerUI
import SwiftUI
import ThymeCore

/// The GitHub repository the family's bug reports go to, and the token phones file them with (PLAN.md §18).
struct IssueTrackerView: View {
    @Environment(AppModel.self) private var model
    @State private var saved: IssueTracker?
    @State private var repository = ""
    @State private var token = ""
    @State private var loading = true
    @State private var saving = false

    var body: some View {
        Form {
            Section { WalkthroughRows("bugReports.github") {
                TextField("owner/repository", text: $repository)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.URL)
                SecureField(saved == nil ? "Token" : "Token (leave empty to keep it)", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } } header: {
                Text("GitHub").walkthroughScrollAnchor("bugReports.github")
            } footer: {
                Text("Each phone files its reports as issues in this repository, with its screenshots attached. Use a private repository, and a fine-grained token for that repository only, with Issues set to Read and write. While any family phone still runs an older ScreenThyme, which commits its screenshots, give it Contents too. Every phone in the family can read the token.")
            }
            Section {
                Button(saving ? "Saving…" : "Save") { Task { await save() } }
                    .disabled(saving || loading || !canSave)
                    .walkthroughTarget("bugReports.save")
            } footer: {
                if let saved {
                    Text("Saved: \(saved.repository), \(Format.relative(saved.updatedAt)).")
                } else if !loading {
                    Text("Not set up: reports wait on each phone until it is.")
                }
            }
        }
        .navigationTitle("Bug reports")
        .walkthrough(Walkthroughs.bugReports, help: .bugReports)
        .bugButton()
        .task { await load() }
    }

    private var canSave: Bool {
        IssueTracker.isValidRepository(repository.trimmingCharacters(in: .whitespaces))
            && !(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && saved == nil)
    }

    private func load() async {
        defer { loading = false }
        guard let store = model.store else { return }
        do {
            saved = try await IssueTrackerService.fetch(store: store)
            repository = saved?.repository ?? ""
        } catch {
            model.showUnlessOffline(error)
        }
    }

    /// After Face ID (PLAN.md §15.16): the token is the family's.
    private func save() async {
        guard let store = model.store,
              await model.unlockPolicyEdits(kidName: nil, reason: "Confirm it's you to change where bug reports go.")
        else { return }
        saving = true
        defer { saving = false }
        let newToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let tracker = IssueTracker(repository: repository, token: newToken.isEmpty ? saved?.token ?? "" : newToken,
                                   updatedAt: Date())
        do {
            try await IssueTrackerService.save(tracker, store: store)
            saved = tracker
            token = ""
        } catch {
            model.show(error)
        }
    }
}
