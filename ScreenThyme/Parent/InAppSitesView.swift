import BugFilerUI
import SwiftUI
import ThymeCore

/// Websites inside apps (`InAppSite`, PLAN.md §15.3): each app and the websites it opens in its own browser, which go
/// through wherever the app does. Edits the policy's draft, like Always Allowed.
struct InAppSitesView: View {
    let items: [UUID: TrackedItem]
    @Binding var entries: [InAppSite]
    @State private var adding = false

    var body: some View {
        let catalog = AppCatalog.shared
        let sorted = entries.sorted { a, b in
            let (x, y) = (items[a.app].flatMap { catalog.name(of: $0, in: items) } ?? "",
                          items[b.app].flatMap { catalog.name(of: $0, in: items) } ?? "")
            return x.localizedCaseInsensitiveCompare(y) == .orderedAscending
        }
        List {
            Section {
                ForEach(sorted) { entry in
                    NavigationLink {
                        SelectedItemsView(title: items[entry.app].flatMap { catalog.name(of: $0, in: items) } ?? "Websites",
                                          items: items,
                                          footer: "Inside this app, these websites (with their subdomains) follow the app's rules, not their own. Websites are listed once the kid's phone has visited them.",
                                          selection: sites(entry.id), choices: Self.websites(items))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            ItemName(item: items[entry.app],
                                     name: items[entry.app].map { catalog.name(of: $0, in: items) ?? $0.displayName })
                            Text(siteNames(entry)).font(.caption).foregroundStyle(.secondary)
                        }
                        .walkthroughArea(entry.id == sorted.first?.id ? "inAppSites.first" : nil)
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { entries.removeAll { $0.id == entry.id } }
                    }
                }
                Button("Add app") { adding = true }.walkthroughTarget("inAppSites.add")
            } header: {
                Text("Apps")
            } footer: {
                Text("Add an app, then tap it to choose the websites it opens.\n\nWebsite blocks go by the website, not the app showing it, so an Always Allowed app's own pages (Libby's Kindle checkout on amazon.com) can be blocked during Downtime. Websites chosen here go through wherever their app does, and a browser that's allowed too opens them as well. Blocked, or a limit or Downtime that names a website itself, still blocks it, inside the app too.")
            }
        }
        .navigationTitle("Websites inside apps")
        .walkthrough(Walkthroughs.inAppSites, help: .inAppSites)
        .bugButton()
        .navigationDestination(isPresented: $adding) {
            ItemSelectionView(title: "Choose an app", items: items, choices: apps,
                              emptyMessage: "Every app in the app scan is already listed.", selection: newApp)
        }
    }

    /// Scanned apps not listed yet.
    private var apps: Set<UUID> {
        let listed = Set(entries.map(\.app))
        return Set(items.values.filter { $0.kind == .app && $0.isScanned && $0.tokenData != nil && !listed.contains($0.id) }
            .map(\.id))
    }

    static func websites(_ items: [UUID: TrackedItem]) -> Set<UUID> {
        Set(items.values.filter { $0.kind == .domain && $0.isScanned && $0.tokenData != nil }.map(\.id))
    }

    /// Choosing an app lists it and goes back.
    private var newApp: Binding<Set<UUID>> {
        Binding(get: { [] }, set: { chosen in
            guard let app = chosen.first else { return }
            entries.append(InAppSite(app: app))
            adding = false
        })
    }

    private func sites(_ id: UUID) -> Binding<Set<UUID>> {
        Binding(get: { entries.first { $0.id == id }?.sites ?? [] },
                set: { sites in if let index = entries.firstIndex(where: { $0.id == id }) { entries[index].sites = sites } })
    }

    private func siteNames(_ entry: InAppSite) -> String {
        let names = entry.sites.compactMap { items[$0] }.compactMap { AppCatalog.shared.name(of: $0, in: items) }.sorted()
        return names.isEmpty ? "No websites yet" : names.joined(separator: ", ")
    }
}
