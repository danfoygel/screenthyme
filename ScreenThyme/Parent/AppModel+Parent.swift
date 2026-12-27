import Foundation
import ThymeCore

/// Parent-side actions: rules, pings, health (PLAN.md §4.6, §4.7).
extension AppModel {
    /// How this parent signs grants and pings: their name from Settings, else which side of the share they're on.
    var senderName: String {
        let name = config.parentName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { return name }
        return config.family?.isOwner == true ? "Parent A" : "Parent B"
    }

    func ping(_ kid: Kid) async {
        guard let store else { return }
        let ping = Ping(kidID: kid.id, at: Date(), from: senderName)
        do {
            try await store.save([ping])
            data.ingest(IngestBatch(pings: [ping]))
            message = "Pinged \(kid.displayName)'s phone."
        } catch {
            show(error)
        }
    }

    /// While the mirror is re-fetched (`FamilyData.isRebuilding`) it can lack a kid's policy and rules, or the
    /// family's places: a save built from it would replace what the kid's phone has.
    var editsBlocked: Bool { data.isRebuilding }

    func refuseWhileRebuilding() -> Bool {
        guard editsBlocked else { return false }
        message = "Still syncing with iCloud. Try again once it finishes."
        return true
    }

    /// Face ID before a change to how apps and websites show for every kid: names, icons, hiding (PLAN.md §15.16).
    private func unlockAppLook() async -> Bool {
        guard !refuseWhileRebuilding() else { return false }
        return await unlockPolicyEdits(kidName: nil, reason: "Confirm it's you to change how apps show for your kids.")
    }

    /// Sets the icon of an app or website for every kid (a scanned item's match's); nil goes back to Apple's. Phones
    /// get it with the zone's changes. Asks for Face ID first.
    func save(iconImage image: Data?, for item: TrackedItem) async {
        guard await unlockAppLook() else { return }
        guard let target = AppIcons.target(for: item, items: data.items) else { return }
        let icon = AppIcon(kind: target.kind, identifier: target.identifier, image: image)
        // Noted for Edits (an icon could hide what an app is), unless it's Apple's icon kept as it was.
        let hadImage = data.appIcons[icon.id]?.image != nil
        let change = image == nil && !hadImage ? nil
            : AppLookChange(at: icon.updatedAt, by: senderName, kind: target.kind, identifier: target.identifier,
                            appleName: AppCatalog.shared.appleName(of: item, in: data.items),
                            what: .icon(chosen: image != nil, name: data.appNames.name(for: item, in: data.items)))
        data.ingest(IngestBatch(appIcons: [icon], appLookChanges: change.map { [$0] } ?? []))
        guard let store else { return }
        do {
            try await PendingSaves.save([icon.record(in: store.zoneID)] + (change.map { [try $0.record(in: store.zoneID)] } ?? []),
                                        to: store)
        } catch { show(error) }
    }

    /// Names an app, website or category for every kid; nil or blank goes back to Apple's name. The whole record is
    /// saved; kids' phones fetch it by name (`KidSync`). Asks for Face ID first; false when nothing was saved.
    @discardableResult
    func save(name: String?, for item: TrackedItem) async -> Bool {
        guard await unlockAppLook() else { return false }
        let names = data.appNames.setting(name, for: item, in: data.items)
        // Noted for Edits, with Apple's name: a name could hide what an app is.
        let named = AppNames.named(item, in: data.items)
        let change = AppLookChange.rename(from: data.appNames.name(for: item, in: data.items), to: name,
                                          at: names.updatedAt, by: senderName, kind: named.kind,
                                          identifier: named.identifier,
                                          appleName: AppCatalog.shared.appleName(of: item, in: data.items))
        data.ingest(IngestBatch(appNames: [names], appLookChanges: change.map { [$0] } ?? []))
        guard let store else { return true }
        do {
            try await PendingSaves.save([names.record(in: store.zoneID)] + (change.map { [try $0.record(in: store.zoneID)] } ?? []),
                                        to: store)
        } catch { show(error) }
        return true
    }

    /// Hides an app or website (a scanned one's match) for every kid by moving it to the Hidden category
    /// (`CustomCategories.hiddenKey`, PLAN.md §15.14), or shows it again by moving it back to Apple's category: hidden,
    /// it leaves every list and its time counts nowhere. A move like any other: Face ID first, and each kid's change
    /// history notes it.
    func setHidden(_ hidden: Bool, _ item: TrackedItem) async {
        let item = AppNames.named(item, in: data.items)
        guard data.categoryMoves.isHidden(item, in: data.items) != hidden else { return }
        await move(item, toKey: hidden ? CustomCategories.hiddenKey : nil)
    }

    /// Moves the apps and websites parents hid before hiding was the Hidden category (`AppNames.legacyHidden`) into it,
    /// for every kid, then saves the family's names without them, so it happens once. Without Face ID, like set-up: it
    /// keeps what parents chose. Names stay as they are if a kid's policy didn't save, to try again next launch.
    func moveLegacyHiddenApps() async {
        let names = data.appNames
        guard !editsBlocked, !names.legacyHidden.isEmpty else { return }
        var moves = data.categoryMoves
        let keys = Set(names.legacyHiddenKeys)
        for key in keys { moves.move(key, to: CustomCategories.hiddenKey) }
        let family = data.categoryFamily
        var saved = true
        for kid in data.sortedKids where data.storedPolicy(for: kid.id) != nil
            || data.items(for: kid.id).values.contains(where: { keys.contains(FamilyCategoryMoves.Key($0)) }) {
            let policy = data.policy(for: kid.id)
            let updated = policy.withCustomCategories(items: data.items(for: kid.id))
                .withFamilyMoves(moves, items: data.items(for: kid.id)).withFamilyCategories(family)
            if updated != policy, !(await send(updated)) { saved = false }
        }
        guard saved else { return }
        let cleared = names.withoutLegacyHidden()
        data.ingest(IngestBatch(appNames: [cleared]))
        guard let store else { return }
        do {
            try await PendingSaves.save([cleared.record(in: store.zoneID)], to: store)
        } catch { show(error) }
    }

    // MARK: - Summaries

    /// Writes the family's summary of the item's app or website when it has none (its details screen is open), on a
    /// parent's phone with Apple Intelligence.
    func summarize(_ item: TrackedItem) async {
        guard isParent, let target = AppSummaries.Target(item, items: data.items) else { return }
        await summarize([target])
    }

    /// Writes summaries for the apps and websites that have none, newest first, when this is the parent's phone that
    /// writes them (`AppSummaries.isWriter`): one phone does it, and every phone shows what it wrote.
    func summarizeNewApps() async {
        guard isParent, AppSummarizer.isAvailable,
              AppSummaries.isWriter(thisPhone: AppModel.phoneID, phones: data.parentPhones.values, now: Date()) else { return }
        await summarize(AppSummaries.needed(data.items.values, have: { data.appSummaries[$0] != nil }))
    }

    /// One at a time, each saved as soon as it's written. Not while the mirror is re-fetched: it can lack summaries
    /// another phone wrote. Offline, it stops without putting the rest off.
    private func summarize(_ targets: [AppSummaries.Target]) async {
        guard let store, AppSummarizer.isAvailable else { return }
        for target in targets {
            guard !Task.isCancelled, !editsBlocked else { return }
            guard data.appSummaries[target.id] == nil else { continue }
            let summary: AppSummary
            switch await AppSummarizer.shared.summarize(target) {
            case let .written(written): summary = written
            case .skipped: continue
            case .stopped: return
            }
            guard data.appSummaries[target.id] == nil else { continue }
            data.ingest(IngestBatch(appSummaries: [summary]))
            try? await PendingSaves.save([summary], to: store)
        }
    }

    /// Saves an alert rule and the kid's rule set, after Face ID (`unlockAlertEdits`); false when nothing was saved.
    @discardableResult
    func save(_ rule: Rule) async -> Bool {
        guard await unlockAlertEdits(kidID: rule.kidID) else { return false }
        data.ingest(IngestBatch(rules: [rule]))
        do {
            if let store { try await PendingSaves.save([rule], to: store) }
            try await publishRuleSet(for: rule.kidID)
        } catch {
            show(error)
        }
        return true
    }

    /// Sends a kid's Screen Time policy; the kid's phone fetches it by name (`KidSync`) or gets it nearby. Notes the
    /// change, with who made it, in the kid's change history. With `until`, the change is temporary: the kid's phone
    /// changes it back then by itself (`TemporaryChange`, PLAN.md §15.10). `startedFrom` is the stored policy a draft
    /// began from, when it was open a while (nil: the stored one now): what the edit changed is what differs from it.
    /// Asks for Face ID first, once while the app stays in the foreground (`unlockPolicyEdits`). False when nothing was
    /// saved: still syncing, or no match.
    @discardableResult
    func save(_ policy: Policy, until: Date? = nil, startedFrom: Policy? = nil) async -> Bool {
        guard !refuseWhileRebuilding(),
              await unlockPolicyEdits(kidName: data.kids[policy.kidID]?.displayName) else { return false }
        await send(policy, until: until, startedFrom: startedFrom)
        return true
    }

    /// Saves without asking for Face ID: for setting up what a newer build adds to a policy, which changes no rule.
    /// False when the save failed (not offline: that's kept to retry).
    @discardableResult
    func send(_ policy: Policy, until: Date? = nil, startedFrom: Policy? = nil) async -> Bool {
        // As the saved copies will have it: the kid's phone answers with their time (`PolicyDelivery`).
        let now = Date().wholeMilliseconds
        // The copy this edit started from, as it saves: another parent's save fetched since then is kept.
        let base = (startedFrom ?? data.storedPolicy(for: policy.kidID))?.current(at: now)
        var policy = policy.current(at: now)
        policy.updatedAt = now
        let before = data.storedPolicy(for: policy.kidID)?.current(at: now)
        let id = UUID()
        if let until {
            policy.temporary.append(TemporaryChange(id: id, until: until, before: before ?? Policy(kidID: policy.kidID),
                                                    after: policy))
        }
        policy.dropSpentTemporaryChanges()
        let change = PolicyChange(id: id, kidID: policy.kidID, at: now, by: senderName, before: before, after: policy,
                                  until: until)
        let changes = change.edits.isEmpty ? [] : [change]
        data.ingest(IngestBatch(policies: [policy], policyChanges: changes))
        nearby.sendUpdates()
        scheduleDeliveryCheck(.changeNotReceived(since: policy.updatedAt, grant: nil), kidID: policy.kidID)
        guard let store else { return true }
        do {
            // Merged with another parent's save made since, if there was one (`PolicySaves`); the history keeps
            // this phone's own edit.
            let saved = try await PolicySaves.save(policy, base: base, store: store)
            if saved != policy {
                data.ingest(IngestBatch(policies: [saved]))
                nearby.sendUpdates()
            }
            try await PendingSaves.save(changes.map { try $0.record(in: store.zoneID) }, to: store)
        } catch {
            show(error)
            return false
        }
        return true
    }

    /// Gives a kid's policy a custom category for each of Apple's categories the kid's phone has seen, moves every
    /// use of an Apple category to its custom category (`Policy.withCustomCategories`, PLAN.md §15.14), and puts the
    /// kid's apps and websites where the family's moves have them (`Policy.withFamilyMoves`). Saves, with a change
    /// history entry, only when that changes something. With `onlyStored`, kids with no policy yet are left as they are.
    func setUpCustomCategories(for kid: Kid, onlyStored: Bool = false) async {
        guard !editsBlocked, !onlyStored || data.storedPolicy(for: kid.id) != nil else { return }
        let policy = data.policy(for: kid.id)
        let items = data.items(for: kid.id)
        let updated = policy.withCustomCategories(items: items).withFamilyMoves(data.categoryMoves, items: items)
            .withFamilyCategories(data.categoryFamily)
        if updated != policy { await send(updated) }
    }

    /// Moves an app or website to the custom category with key `category` for every kid: the same bundle ID or domain
    /// moves in each kid's policy (`FamilyCategoryMoves`), saved for each it changes. Kids with no policy yet get it at
    /// set-up. `item` is any kid's copy of it (the family Categories screen shows the most used one).
    func move(_ item: TrackedItem, to category: String) async {
        // "<category> (Apple's)", Apple's own category for this copy, is back to Apple's for every kid: another kid's
        // phone may file the app elsewhere, and there it goes back to that.
        await move(item, toKey: category == item.category ? nil : category)
    }

    /// Moves an app or website to the category with key `category` for every kid; nil is back to Apple's.
    private func move(_ item: TrackedItem, toKey category: String?) async {
        guard !refuseWhileRebuilding(), await unlockPolicyEdits(kidName: nil) else { return }
        var moves = data.categoryMoves
        moves.move(item, to: category)
        // A category a kid's phone hasn't seen is added with the family's name: saved under its key, that kid's newer
        // policy would undo a rename for every kid (`FamilyCategories` goes by the newest).
        let family = data.categoryFamily
        for other in categoryKids(having: item) {
            let policy = data.policy(for: other.id)
            let updated = policy.withFamilyMoves(moves, items: data.items(for: other.id)).withFamilyCategories(family)
            if updated != policy { await save(updated) }
        }
    }

    /// Kids whose policies hold the family's categories: those with a saved policy, or every kid while none has one.
    /// With `item`, also the kids who have its app or website: the family's moves are read from the policies, so a move
    /// of one only a kid with no policy has would otherwise be lost.
    private func categoryKids(having item: TrackedItem? = nil) -> [Kid] {
        let key = item.map(FamilyCategoryMoves.Key.init)
        let kids = data.sortedKids.filter { kid in
            data.storedPolicy(for: kid.id) != nil
                || key.map { key in data.items(for: kid.id).values.contains { FamilyCategoryMoves.Key($0) == key } } == true
        }
        return kids.isEmpty ? data.sortedKids : kids
    }

    /// Adds a category of the family's own for every kid (PLAN.md §15.14), after Face ID; false when the name is taken
    /// or there was no match.
    @discardableResult
    func addCategory(_ name: String) async -> Bool {
        guard !refuseWhileRebuilding(), await unlockPolicyEdits(kidName: nil) else { return false }
        guard !data.categoryFamily.isTaken(name) else {
            message = "There's already a category called \u{201C}\(name.trimmingCharacters(in: .whitespaces))\u{201D}."
            return false
        }
        for other in categoryKids() {
            var policy = data.policy(for: other.id)
            guard policy.addOwnCategory(name) != nil else { continue }
            await save(policy)
        }
        return true
    }

    /// Renames category `key` for every kid, after Face ID; blank goes back to its key (Apple's name, or the one it was
    /// made with).
    @discardableResult
    func renameCategory(_ key: String, to name: String) async -> Bool {
        guard !refuseWhileRebuilding(), await unlockPolicyEdits(kidName: nil) else { return false }
        let blank = name.trimmingCharacters(in: .whitespaces).isEmpty
        guard blank || !data.categoryFamily.isTaken(name, except: key) else {
            message = "There's already a category called \u{201C}\(name.trimmingCharacters(in: .whitespaces))\u{201D}."
            return false
        }
        for other in categoryKids() {
            var policy = data.policy(for: other.id)
            policy.renameCategory(key, to: name)
            if policy != data.policy(for: other.id) { await save(policy) }
        }
        return true
    }

    /// Removes a category of the family's own for every kid, with Downtime, limits and lists that name it; its apps go
    /// back to Apple's categories. Asks for Face ID: rules change.
    func removeCategory(_ key: String) async {
        guard !refuseWhileRebuilding(), await unlockPolicyEdits(kidName: nil) else { return }
        var moves = data.categoryMoves
        moves.emptying(key)
        var family = data.categoryFamily
        family.remove(key)
        for other in categoryKids() {
            let policy = data.policy(for: other.id)
            var updated = policy
            updated.removeOwnCategory(key)
            updated = updated.withFamilyMoves(moves, items: data.items(for: other.id)).withFamilyCategories(family)
            if updated != policy { await save(updated) }
        }
    }

    /// Development: launched with `-applyCategoryPlan`, applies Documents/category-plan.json (`CategoryPlan`: names,
    /// own categories, moves, hidden apps) for every kid, then deletes it. Once per process; like `-addTestRules` it
    /// skips Face ID. Copy the file with `xcrun devicectl device copy to --domain-type appDataContainer`.
    func handleCategoryPlanArgument(now: Date = Date()) async {
        guard ProcessInfo.processInfo.arguments.contains("-applyCategoryPlan"), !categoryPlanHandled else { return }
        guard !editsBlocked else {
            message = "Category plan not applied: still syncing with iCloud. Launch again once it finishes."
            return
        }
        categoryPlanHandled = true
        let url = URL.documentsDirectory.appending(path: "category-plan.json")
        do {
            let plan = try JSONDecoder().decode(CategoryPlan.self, from: Data(contentsOf: url))
            let kids = data.sortedKids.filter { data.storedPolicy(for: $0.id) != nil }
            let before = kids.map { data.policy(for: $0.id) }
            let after = try plan.applied(to: before, items: data.items)
            for (old, new) in zip(before, after) where old != new { await save(new) }
            try? FileManager.default.removeItem(at: url)
            message = "Category plan applied: \(plan.moves.count) moves, \(plan.custom.count) new categories, "
                + "\(plan.renamed.count) renamed, \(plan.hidden.count) hidden."
        } catch {
            message = "Category plan not applied: \(error)"
        }
    }

    /// Answers a kid's request for more time; the kid's phone fetches the grant by name or gets it nearby. Offline,
    /// the grant waits in `PendingSaves`. Approving asks for Face ID first (`unlockPolicyEdits`); declining doesn't.
    /// Approving a request to always allow an app saves the policy with it allowed first.
    func answer(_ request: TimeRequest, approved: Bool, minutes: Int?) async {
        if approved {
            guard await unlockPolicyEdits(kidName: data.kids[request.kidID]?.displayName) else { return }
        }
        let grant = TimeGrant(request: request, approved: approved, minutes: minutes, at: Date(), by: senderName)
        let policy = data.policy(for: request.kidID)
        let allowing = policy.applying(grant)
        if allowing != policy {
            guard await save(allowing) else { return }
        }
        data.ingest(IngestBatch(grants: [grant]))
        nearby.sendUpdates()
        // The kid's phone fetches answers only to today's requests.
        if approved, DayKey(request.at) == DayKey(grant.at) { scheduleDeliveryCheck(.changeNotReceived(since: grant.at, grant: grant.requestID), kidID: grant.kidID) }
        guard let store else { return }
        do { try await PendingSaves.save([grant], to: store) } catch { show(error) }
    }

    /// Ends a running approval early, a parent's or the kid's own (PLAN.md §15.12): the same record, with its end. The
    /// kid's phone fetches it at its next wake or gets it nearby, and blocks again.
    func end(_ grant: TimeGrant) async {
        // The mirror's copy as it is now, so an end keeps another parent's change.
        let current = TimeGrant.latest(grant, data.grants[grant.requestID] ?? grant)
        guard current.endedAt == nil else { return }
        let ended = current.ending(at: Date(), by: senderName)
        data.ingest(IngestBatch(grants: [ended]))
        nearby.sendUpdates()
        guard let store else { return }
        do { try await PendingSaves.save([ended], to: store) } catch { show(error) }
    }

    /// Changes how long a running approval lasts, a parent's or the kid's own (PLAN.md §15.12): the same record, with
    /// the new minutes and who changed it. They count from when it was applied, so a length shorter than what's been
    /// used ends it at once. More time asks for Face ID, as approving does (§15.16); less doesn't, as ending doesn't.
    func change(_ grant: TimeGrant, to minutes: Int?) async {
        // The mirror's copy as it is now, not the one the screen showed: another parent may have ended or changed it
        // meanwhile, and saving an older copy would undo that in iCloud. Read again after Face ID, which waits.
        func latest() -> TimeGrant { TimeGrant.latest(grant, data.grants[grant.requestID] ?? grant) }
        if latest().isLonger(minutes) {
            guard await unlockPolicyEdits(kidName: data.kids[grant.kidID]?.displayName) else { return }
        }
        let current = latest()
        guard current.endedAt == nil, minutes != current.minutes else { return }
        let changed = current.changing(to: minutes, at: Date(), by: senderName)
        data.ingest(IngestBatch(grants: [changed]))
        nearby.sendUpdates()
        guard let store else { return }
        do { try await PendingSaves.save([changed], to: store) } catch { show(error) }
    }

    /// The kid's whole rule list as one record, which the kid's monitor extension fetches by name (`KidSync`), and
    /// this phone sends to the kid's phone nearby.
    private func publishRuleSet(for kidID: UUID) async throws {
        let set = RuleSet(kidID: kidID, rules: data.rules(for: kidID))
        rememberPublished(set)
        nearby.sendUpdates()
        if let store { try await PendingSaves.save([set], to: store) }
    }

    /// Development: launched with `-addTestRules <kid name>`, saves one rule of each kid-side kind for that kid, set
    /// to fire soon; `-removeTestRules <kid name>` deletes them. Once per process; the ids are stable, so adding again
    /// updates the rules instead of adding more.
    func handleTestRuleArguments(now: Date = Date()) async {
        let arguments = ProcessInfo.processInfo.arguments
        func kid(after flag: String) -> Kid? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return data.sortedKids.first { $0.displayName == arguments[index + 1] }
        }
        guard !testRulesHandled else { return }
        if let kid = kid(after: "-addTestRules") {
            testRulesHandled = true
            let total = data.fires(kid: kid.id, day: DayKey(now)).map(\.minute).max() ?? 0
            let hour = Calendar.current.component(.hour, from: now) * 60
            let rules = [
                Rule(id: testRuleID("total", kid: kid), kidID: kid.id,
                     condition: .dailyThreshold(itemID: nil, minutes: (total / 5 + 3) * 5)),
                Rule(id: testRuleID("session", kid: kid), kidID: kid.id, condition: .longSession(minutes: 15)),
                Rule(id: testRuleID("quiet", kid: kid), kidID: kid.id,
                     condition: .quietHours(name: "Test quiet hours", startMinute: hour,
                                            endMinute: min(hour + 120, 24 * 60 - 1), weekdays: [], repeatEvery: 30)),
                Rule(id: testRuleID("new", kid: kid), kidID: kid.id, condition: .newApp),
            ]
            data.ingest(IngestBatch(rules: rules))
            do {
                try await store?.save(rules)
                try await publishRuleSet(for: kid.id)
                message = "Added \(rules.count) test rules for \(kid.displayName)."
            } catch {
                show(error)
            }
        } else if let kid = kid(after: "-removeTestRules") {
            testRulesHandled = true
            let names = ["total", "session", "quiet", "new"].map {
                "\(Rule.recordType).\(testRuleID($0, kid: kid).uuidString)"
            }
            data.ingest(IngestBatch(deletedRecordNames: names))
            do {
                try await store?.delete(recordNames: names)
                try await publishRuleSet(for: kid.id)
                message = "Removed the test rules for \(kid.displayName)."
            } catch {
                show(error)
            }
        }
    }

    private func testRuleID(_ name: String, kid: Kid) -> UUID {
        Replay.stableUUID("test-rule", kid.id.uuidString, name)
    }

    /// Development, for screenshots in the Simulator (`Tools/ScreenMap/shot.sh`'s launch arguments): made-up records
    /// for a test kid's screens the replayed day leaves empty (`SampleData`). `-addTestGrants <kid name>`: requests for
    /// more time and every kind of answer, today, on the kid's first limit (or a new "Games" limit);
    /// `-addTestCategories <kid name>`: Apple's category items for the kid's apps, with their custom categories;
    /// `-addTestPolicyChanges <kid name>`: change history, the newest saves, one changing only a ruleset;
    /// `-addTestProhibited <kid name>`: a family policy prohibiting Games as the kid's Default (with -addTestCategories,
    /// so the kid has Apple's Games category); `-addTestGoals <kid name>`: a goal on the kid's first limit and two weeks of
    /// its history. Any of them together. `-addTestRebuild` (no kid): the Syncing notice of a
    /// re-fetch under way, for this launch only.
    /// Simulator builds only, and only for a test kid: the records go into this phone's mirror and nowhere else. A
    /// real phone's mirror would keep them, and later send a test kid's phone the made-up approvals nearby, or save the
    /// sample policy to iCloud with the next edit, so device builds leave this out. Stable ids, so a second launch
    /// replaces them instead of adding more. Says nothing when it works: an alert would cover the screen being shot.
    func handleSampleDataArguments(now: Date = Date()) {
        #if targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        var batch = IngestBatch()
        var refused: [String] = []
        if arguments.contains("-addTestRebuild") { data.showSampleRebuild(now: now) }
        // The Simulator has no iCloud account, so no Wife360 places (`refreshWife360Places` leaves these alone).
        if arguments.contains("-addTestPlaces") { data.wife360Places = SampleData.places }
        for flag in ["-addTestGrants", "-addTestCategories", "-addTestPolicyChanges", "-addTestProhibited", "-addTestOverride",
                     "-addTestGoals"]
        where !sampleDataHandled.contains(flag) {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { continue }
            let name = arguments[index + 1]
            // No such kid yet (the screen tour's setup launches before it makes one): the next launch tries again.
            guard let kid = data.sortedKids.first(where: { $0.displayName == name }) else { continue }
            sampleDataHandled.insert(flag)
            guard kid.isTest else {
                refused.append("\(flag) \(name)")
                continue
            }
            // Each on what the batch already holds for the kid, so the switches can be combined.
            let policy = batch.policies.last { $0.kidID == kid.id } ?? data.storedPolicy(for: kid.id) ?? Policy(kidID: kid.id)
            switch flag {
            case "-addTestGrants":
                let sample = SampleData.moreTime(kid: kid, policy: policy, now: now)
                if sample.policy != policy { batch.policies.append(sample.policy) }
                batch.requests += sample.requests
                batch.grants += sample.grants
            case "-addTestCategories":
                let sample = SampleData.categories(kid: kid, items: data.items(for: kid.id), policy: policy, now: now)
                if sample.policy != policy { batch.policies.append(sample.policy) }
                batch.items += sample.items
            case "-addTestProhibited":
                let sample = SampleData.prohibited(kid: kid, policy: policy, now: now)
                if sample.policy != policy { batch.policies.append(sample.policy) }
                batch.familyPolicies.append(sample.familyPolicy)
            case "-addTestOverride":
                let sample = SampleData.override(kid: kid, policy: policy, now: now)
                if sample.policy != policy { batch.policies.append(sample.policy) }
                batch.familyPolicies += sample.familyPolicies
            case "-addTestGoals":
                let sample = SampleData.goals(kid: kid, policy: policy, now: now)
                if sample.policy != policy { batch.policies.append(sample.policy) }
                batch.limitGoalDays += sample.days
            default:
                batch.policyChanges += SampleData.policyChanges(kid: kid, now: now)
            }
        }
        if !batch.isEmpty { data.ingest(batch) }
        if !refused.isEmpty {
            message = "No sample data for \(refused.joined(separator: ", ")): only for a test kid."
        }
        #endif
    }

    /// Deletes an alert rule, after Face ID: without one, a kid could stop an alert about them.
    func delete(_ rule: Rule) async {
        guard await unlockAlertEdits(kidID: rule.kidID) else { return }
        let name = "\(Rule.recordType).\(rule.id.uuidString)"
        data.ingest(IngestBatch(deletedRecordNames: [name]))
        // The rule set is what kid phones read, so it goes out even when the deletion can't (offline).
        do { try await store?.delete(recordNames: [name]) } catch { show(error) }
        do { try await publishRuleSet(for: rule.kidID) } catch { show(error) }
    }

    private func unlockAlertEdits(kidID: UUID) async -> Bool {
        guard !refuseWhileRebuilding() else { return false }
        let name = data.kids[kidID]?.displayName
        return await unlockPolicyEdits(kidName: name,
                                       reason: "Confirm it's you to change \(name.map { "\($0)'s" } ?? "your kids'") alerts.")
    }

    /// The kid phone's charge, from its heartbeat (`BatteryReading.latest`).
    func battery(for kid: Kid) -> BatteryReading? {
        BatteryReading.latest(heartbeat: data.heartbeats[kid.id], reports: data.energyReports(for: kid.id))
    }

    /// The kid's staleness rule: hours of silence, and the waking window's start and end minutes.
    private func staleness(for kid: Kid) -> (Int, Int, Int) {
        data.rules(for: kid.id).lazy.compactMap { rule -> (Int, Int, Int)? in
            guard rule.enabled, case let .staleness(hours, start, end) = rule.condition else { return nil }
            return (hours, start, end)
        }.first ?? (3, 7 * 60, 22 * 60)
    }

    /// When the kid's phone was last heard from, or nil if never (`HealthEvaluator.lastHeard`).
    func lastHeard(kid: UUID) -> Date? {
        HealthEvaluator.lastHeard(latest: data.heartbeats[kid], lastFireAt: data.lastFireAt[kid],
                                  energy: data.latestEnergyReport(for: kid))
    }

    func healthIssues(for kid: Kid, now: Date = Date()) -> [HealthIssue] {
        let staleness = staleness(for: kid)
        var issues = HealthEvaluator.issues(latest: data.heartbeats[kid.id], lastFireAt: data.lastFireAt[kid.id],
                                            energy: data.latestEnergyReport(for: kid.id), now: now, staleHours: staleness.0, wakingStartMinute: staleness.1,
                                            wakingEndMinute: staleness.2, delivery: delivery(for: kid.id, now: now).waiting)
        if hasFetchedThisLaunch, buildCheck(now: now).isBehind(kid: kid.id) { issues.append(.outdatedBuild) }
        return issues
    }

    /// Which family phones run an older build than the newest, this one included. Test kids have no phone.
    func buildCheck(now: Date = Date()) -> BuildCheck {
        var heard: [UUID: Date] = [:]
        for kid in data.kids.values where !kid.isTest {
            heard[kid.id] = lastHeard(kid: kid.id)
        }
        return BuildCheck.check(Array(data.phoneBuilds.values), kidsHeard: heard, now: now)
    }

    /// How the Kids screen and Settings name a phone, mid-sentence.
    func phoneName(_ phone: PhoneBuild) -> String {
        phone.id == AppModel.phoneID ? "this phone" : "\(phone.name)'s phone"
    }

    /// Whether the kid's latest policy and the parents' answers have reached the kid's phone (`PolicyReceipt`).
    func delivery(for kidID: UUID, now: Date = Date()) -> PolicyDelivery.Status {
        PolicyDelivery.status(policy: data.storedPolicy(for: kidID), receipt: data.receipt(kid: kidID),
                              grants: data.grants.values.filter { $0.kidID == kidID }, requests: data.requests, now: now)
    }

    /// When the card says a change is waiting for the kid's phone: well before parents are notified.
    static let deliveryBadgeAfter: TimeInterval = 5 * 60

    /// Notifies each urgent issue once until it clears. A change this phone made notifies on time by itself
    /// (`scheduleDeliveryCheck`); here, once it arrived, its notification is called off. "Offline since…" waits for
    /// a second check 2 minutes later (`IssueHold`): one fetch can be behind CloudKit and show a phone that just
    /// reported as silent. While the app is open the 30 s poll is that check; otherwise a background refresh is asked
    /// for, which iOS may run later.
    func notifyHealthIssues(now: Date = Date()) {
        let defaults = UserDefaults.standard
        var notified = Set(defaults.stringArray(forKey: "notifiedHealthIssues") ?? [])
        var scheduled = Set(defaults.stringArray(forKey: Self.scheduledDeliveryKey) ?? [])
        let held = (defaults.dictionary(forKey: Self.heldIssuesKey) as? [String: Date]) ?? [:]
        var current = Set<String>()
        var waiting = Set<String>()
        var urgent: [(kid: Kid, issue: HealthIssue, key: String, holdKey: String?)] = []
        for kid in data.sortedKids where !kid.isTest {
            for pending in delivery(for: kid.id).waiting {
                waiting.insert("\(kid.id).\(HealthIssue.changeNotReceived(since: pending.since, grant: pending.grant).kind)")
            }
            for issue in healthIssues(for: kid, now: now) where issue.isUrgent {
                // A mirror that is re-fetching, or hasn't synced since the silence began, may only be behind.
                // One already notified stays notified until it clears.
                if case let .stale(since) = issue, !notified.contains("\(kid.id).\(issue.kind)"),
                   !IssueHold.copyCanConfirmStale(since: since, staleHours: staleness(for: kid).0,
                                                  lastSyncAt: lastSyncAt, isRebuilding: data.isRebuilding,
                                                  isCatchingUp: isCatchingUp) { continue }
                let key = "\(kid.id).\(issue.kind)"
                // One already notified stays notified until it clears, whatever it says now.
                let holdKey = notified.contains(key) ? nil : issue.holdKey.map { "\(kid.id).\($0)" }
                urgent.append((kid, issue, key, holdKey))
            }
        }
        let hold = IssueHold.check(seen: Set(urgent.compactMap(\.holdKey)), firstSeen: held, now: now)
        for (kid, issue, key, holdKey) in urgent {
            if let holdKey, !hold.confirmed.contains(holdKey) { continue }
            current.insert(key)
            if !notified.contains(key), !scheduled.contains(key) {
                Notifier.post(id: key, title: "\(kid.displayName)'s phone", body: issue.summary)
            }
        }
        if let recheckAt = hold.recheckAt { BackgroundRefresh.schedule(at: recheckAt) }
        let arrived = scheduled.subtracting(waiting)
        Notifier.cancel(ids: Array(arrived))
        scheduled.subtract(arrived)
        notified = current
        defaults.set(Array(notified), forKey: "notifiedHealthIssues")
        defaults.set(Array(scheduled), forKey: Self.scheduledDeliveryKey)
        defaults.set(hold.firstSeen, forKey: Self.heldIssuesKey)
    }

    private static let scheduledDeliveryKey = "scheduledDeliveryChecks"
    /// When each held issue (`IssueHold`) was first seen, by kid and hold key.
    private static let heldIssuesKey = "heldHealthIssues"

    /// A change or approval this phone just sent: notifies after `HealthEvaluator.deliveryWarning` unless the kid's
    /// phone says it arrived first (`notifyHealthIssues` calls it off). Not for test kids, or a phone that sends no
    /// receipts (an older build), which could never call it off.
    private func scheduleDeliveryCheck(_ issue: HealthIssue, kidID: UUID) {
        guard let kid = data.kids[kidID], !kid.isTest, data.receipt(kid: kidID) != nil else { return }
        let key = "\(kidID).\(issue.kind)"
        Notifier.post(id: key, title: "\(kid.displayName)'s phone", body: issue.summary,
                      after: HealthEvaluator.deliveryWarning)
        let defaults = UserDefaults.standard
        defaults.set(Array(Set(defaults.stringArray(forKey: Self.scheduledDeliveryKey) ?? []).union([key])),
                     forKey: Self.scheduledDeliveryKey)
    }

    /// This phone's status for the family (`ParentPhone`), as it is now.
    func thisParentPhone(notifications: PermissionState?, now: Date = Date()) -> ParentPhone {
        ParentPhone(id: AppModel.phoneID, name: config.parentName ?? "", deviceModel: EnergyMeter.deviceModel,
                    appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
                    at: now, batteryLevel: EnergyMeter.batteryLevel(), lowPowerMode: DevicePermissions.lowPowerMode,
                    lastSyncAt: lastSyncAt, pendingSaves: PendingSaves.count,
                    nearbyKids: nearby.peers.compactMap(\.hello.kidID), notifications: notifications,
                    isTest: config.testMode, writesSummaries: AppSummarizer.isAvailable)
    }

    /// Saves this phone's status for the other parent's Settings, after a refresh, when something shown changed or
    /// every 10 minutes (`ParentPhone.needsSave`). Not through `PendingSaves`: offline, the next refresh tries again
    /// with a newer one.
    func publishParentPhone() async {
        guard isParent, let store else { return }
        let key = "savedParentPhone"
        let phone = thisParentPhone(notifications: await DevicePermissions.notifications)
        let saved = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder.thyme.decode(ParentPhone.self, from: $0) }
        guard phone.needsSave(after: saved) else { return }
        do {
            try await store.save([phone])
            UserDefaults.standard.set(try? JSONEncoder.thyme.encode(phone), forKey: key)
            data.ingest(IngestBatch(parentPhones: [phone]))
        } catch {
            // Offline or iCloud busy: tried again at the next refresh, 30 s later while the app is open.
        }
    }

    func timeline(kid: UUID, day: DayKey) -> (input: DayInput, timeline: DayTimeline) {
        var input = DayInput(fires: data.fires(kid: kid, day: day), samples: data.samples(kid: kid, day: day),
                             dayStart: day.start())
        let items = data.items(for: kid).values
        input.websites = Set(items.filter { $0.kind == .domain }.map(\.id))
        input.browsers = Set(items.filter { $0.kind == .app && BuiltInApps.showsWebsites($0.identifier) }.map(\.id))
        input.aliases = ItemAliases.build(items)
        input.overlays = Set(items.filter(\.isOverlay).map(\.id))
        return (input, Reconstructor.build(input))
    }
}

extension HealthIssue {
    /// Stable per kind, so "offline since 3:12" and "offline since 3:40" count as the same issue.
    var kind: String {
        switch self {
        case .neverReported: "never"
        case .notAuthorized: "auth"
        case .dataAccessLost: "data-access"
        case .activitiesMissing: "activities"
        case .stale: "stale"
        case .backlog: "backlog"
        case let .permissionDenied(permission): "permission.\(permission.rawValue)"
        case .lowPowerMode: "low-power"
        // Each change once: a new save or approval is a new issue.
        case let .changeNotReceived(since, grant): grant.map { "delivery.grant.\($0)" }
            ?? "delivery.change.\(Int(since.timeIntervalSince1970))"
        case .outdatedBuild: "outdated-build"
        case .noWife360Places: "wife360-places"
        }
    }
}

@MainActor private var testRulesHandled = false
@MainActor private var categoryPlanHandled = false
@MainActor private var sampleDataHandled: Set<String> = []

extension FamilyData {
    /// A kid's policy on `day`: as it is now for today, as it was at the day's end before.
    func policy(on day: DayKey, kid: UUID) -> Policy {
        guard day < DayKey(Date()) else { return policy(for: kid) }
        return storedPolicy(for: kid, at: day.end().addingTimeInterval(-1)) ?? policy(for: kid)
    }

    /// A kid's apps whose use in the week to `today` was their website's (`WebMirror`), from the kid's samples and the
    /// last import of Apple's apps list its heartbeat gives.
    func webMirrored(kid: UUID, items: [UUID: TrackedItem], today: DayKey, days: Int = WebMirror.days) -> Set<UUID> {
        var mirror = WebMirror()
        for day in 0..<days { mirror.add(samples(kid: kid, day: today.adding(days: -day)), items: items) }
        return mirror.mirrored(items: items, today: today, lastImport: heartbeats[kid]?.lastTokenPairing, days: days)
    }

    /// The kids the family's Categories screen shows (`kid`, or every kid when nil or no longer in the family), with
    /// each one's policy and items as they are now and its use from `tallies` (none until they're worked out), for
    /// `FamilyCategoryList`.
    func categoryUses(kid: UUID? = nil, tallies: [UUID: FamilyCategoryList.KidTally] = [:]) -> [FamilyCategoryList.KidUse] {
        categoryKids(kid).map { kid in
            let tally = tallies[kid] ?? FamilyCategoryList.KidTally()
            return FamilyCategoryList.KidUse(policy: policy(for: kid), items: items(for: kid),
                                             seconds: tally.seconds)
        }
    }

    /// `kid` when it's in the family, else every kid, in a stable order.
    func categoryKids(_ kid: UUID?) -> [UUID] {
        if let kid, kids[kid] != nil { return [kid] }
        return kids.keys.sorted { $0.uuidString < $1.uuidString }
    }

    /// What the Categories screen needs to add up `kid`'s use (or every kid's) over `range` to `today`, read here on
    /// the main actor so `CategoryTallies.load` can do the reading and adding off it.
    func categoryTallyInputs(kid: UUID?, range: CategoryRange, today: DayKey) -> CategoryTallies.Inputs {
        let days = range.days(today: today)
        let kids = categoryKids(kid).map { kid in
            CategoryTallies.Kid(id: kid, items: items(for: kid), lastImport: heartbeats[kid]?.lastTokenPairing,
                                files: Array(zip(days, sampleFiles(kid: kid, days: days))))
        }
        return CategoryTallies.Inputs(range: range, today: today, kids: kids,
                                      keptSince: range.keptSince(today: today,
                                                                 firstSampleDays: kids.map { firstSampleDay(kid: $0.id) }))
    }

    /// Each category's most used apps and websites in the week to `today`, across every kid (`CategoryExamples`), by
    /// category key: what the family policy screen shows under each category. A category with fewer than three that
    /// week is filled up from the 30 days to `today`. Counted as the Categories screen counts
    /// (`CategoryUsage.seconds`), with each kid's moves. Each kid's days are read once, for both windows.
    func categoryExamples(today: DayKey = DayKey(Date())) -> [String: [CategoryExamples.Example]] {
        var week: [CategoryExamples.KidUse] = []
        var month: [CategoryExamples.KidUse] = []
        for kid in kids.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            let items = items(for: kid)
            let days = (0..<30).map { samples(kid: kid, day: today.adding(days: -$0)) }
            let categorized = CustomCategories(policy: policy(for: kid), items: items).categorizing(items)
            week.append(CategoryExamples.KidUse(seconds: CategoryUsage.seconds(days: Array(days.prefix(7)), items: items),
                                                items: categorized,
                                                mirrored: webMirrored(kid: kid, items: items, today: today)))
            month.append(CategoryExamples.KidUse(seconds: CategoryUsage.seconds(days: days, items: items),
                                                 items: categorized,
                                                 mirrored: webMirrored(kid: kid, items: items, today: today, days: 30)))
        }
        let recent = CategoryExamples.build(week)
        return CategoryExamples.filling(recent, from: CategoryExamples.build(month))
    }
}

/// The family Categories screen's use over a range, worked out off the main thread: a year is 365 days of samples a
/// kid, too many to read and add up on every redraw.
enum CategoryTallies {
    struct Kid: Sendable {
        var id: UUID
        var items: [UUID: TrackedItem]
        var lastImport: Date?
        /// The kid's sample file for each day of the range.
        var files: [(day: DayKey, file: DayRecordFile<UsageSample>)]
    }

    struct Inputs: Sendable {
        var range: CategoryRange
        var today: DayKey
        var kids: [Kid]
        /// The first day with samples, when the phone holds less than the range (`CategoryRange.keptSince`).
        var keptSince: DayKey?
    }

    /// Each kid's tally, read from its day files without rewriting them (`DayRecordFile.read`); nil once cancelled
    /// (the range, kid or data changed meanwhile).
    @concurrent
    static func load(_ inputs: Inputs) async -> [UUID: FamilyCategoryList.KidTally]? {
        var tallies: [UUID: FamilyCategoryList.KidTally] = [:]
        for kid in inputs.kids {
            var days: [DayKey: [UsageSample]] = [:]
            for (day, file) in kid.files {
                if Task.isCancelled { return nil }
                days[day] = UsageSample.latestPerStart(Array(file.read().values))
            }
            tallies[kid.id] = FamilyCategoryList.tally(days: days, items: kid.items, range: inputs.range,
                                                       today: inputs.today, lastImport: kid.lastImport)
        }
        return Task.isCancelled ? nil : tallies
    }
}
