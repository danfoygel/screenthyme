import XCTest

/// The screen map's screenshots (Tools/ScreenMap): walks every screen the Simulator can reach, in single-phone test
/// mode with a replayed synthetic day for a test kid, and saves each as <SCREEN_TOUR_OUT>/<k|p>-<key>.png, named
/// after its box in Tools/ScreenMap/build.py. Run by Tools/ScreenMap/capture.sh from a fresh install, in one go: the
/// tests run in name order, test1Setup first (it makes the test kid and their day), then any of the others, each from
/// a fresh launch.
///
/// Speed: XCUITest waits for the app to idle after each tap, and `-screenTour` turns the app's animations off, so the
/// helpers wait only for what they need next (polling, not `waitForExistence`) and `snap` settles briefly.
@MainActor
final class ScreenTour: XCTestCase {
    let env = ProcessInfo.processInfo.environment
    var out: String { env["SCREEN_TOUR_OUT"] ?? NSTemporaryDirectory() }
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        // Bug reports go to a pretend GitHub in memory, with two example issues (PLAN.md §18).
        app.launchArguments = ["-screenTour", "-pretendGitHub", "-addTestPlaces"]
        // More from Tools/ScreenMap/shot.sh, as words: sample data for a test kid ("-addTestGrants Leo",
        // `AppModel.handleSampleDataArguments`).
        app.launchArguments += (env["SCREEN_TOUR_ARGS"] ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        // The replayed day's alerts arrive as banners, which otherwise hold up each tap until they're gone.
        addUIInterruptionMonitor(withDescription: "Notification banner") { banner in
            guard banner.identifier == "NotificationShortLookView" else { return false }
            banner.swipeUp(velocity: .fast)
            return true
        }
        app.launch()
    }

    // MARK: Helpers

    func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 0.3)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        print("TOUR saved \(name)")
    }

    /// Polls `condition` every 0.1 s until it holds or `timeout` passes.
    @discardableResult
    func wait(_ timeout: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return true
    }

    /// `waitForExistence` checks only once a second, even for an element that's already there.
    @discardableResult
    func appear(_ el: XCUIElement, _ timeout: TimeInterval = 5) -> Bool {
        wait(timeout) { el.exists }
    }

    /// The band of the screen a tap reaches: below the top navigation bar (rows scrolled under it are still
    /// "hittable"), above the floating tab bar.
    func band() -> ClosedRange<CGFloat> {
        let tabBar = app.tabBars.firstMatch
        let bottom = tabBar.exists ? tabBar.frame.minY - 4 : app.frame.maxY - 30
        let top = max(90, app.navigationBars.allElementsBoundByIndex.last?.frame.maxY ?? 0)
        return top...max(top, bottom)
    }

    func inView(_ el: XCUIElement, _ band: ClosedRange<CGFloat>) -> Bool {
        // A missing element's properties retry for 2 s before failing.
        el.exists && el.isHittable && band.contains(el.frame.midY)
    }

    /// A button labelled `label` (or starting with it) that a tap reaches now: a row on screen, or a toolbar button
    /// (Save, Done, Cancel, the bug) in the frontmost navigation bar. Rows win, so "Report a problem" is the kid
    /// home's row, not the bug.
    func reachable(_ label: String) -> XCUIElement? {
        let band = band()
        for predicate in [NSPredicate(format: "label == %@", label), NSPredicate(format: "label BEGINSWITH %@", label)] {
            let rows = app.buttons.matching(predicate).allElementsBoundByIndex
            if let el = rows.first(where: { inView($0, band) }) { return el }
            let bars = app.navigationBars.buttons.matching(predicate).allElementsBoundByIndex
            if let el = bars.last(where: { $0.isHittable }) { return el }
        }
        return nil
    }

    /// What's on screen, to tell when a scroll stops moving anything: the end of the list.
    func fingerprint() -> [String] {
        guard let root = try? app.snapshot() else { return [] }
        var seen: [String] = []
        func walk(_ s: XCUIElementSnapshot) {
            if s.elementType == .staticText || s.elementType == .button { seen.append("\(s.label)@\(Int(s.frame.minY))") }
            s.children.forEach(walk)
        }
        walk(root)
        return seen
    }

    /// Scrolls the list most of a screen, down (or `up`), with a hold before letting go so it doesn't fling past rows.
    func page(up: Bool = false) {
        let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        (up ? high : low).press(forDuration: 0.05, thenDragTo: up ? low : high, withVelocity: .fast, thenHoldForDuration: 0.1)
    }

    /// Waits for `find` while the screen is still changing (up to `wait`), then pages down to the list's end and back
    /// up to its top, or up first when `above` says so: lists build rows only as they scroll into view. A page can leave
    /// `near` (what `find` looks for) just outside the band, under a bar: a short drag then brings it in.
    func scrollTo(_ what: String, wait: TimeInterval = 1.5, above: () -> Bool = { false }, near: XCUIElement? = nil,
                  _ find: () -> XCUIElement?) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(wait)
        var shown = fingerprint()
        while true {
            if let el = find() { return el }
            if Date() > deadline { break }
            Thread.sleep(forTimeInterval: 0.15)
            let now = fingerprint()
            if now == shown { break }
            shown = now
        }
        for up in above() ? [true, false] : [false, true] {
            var last = fingerprint()
            for _ in 0..<15 {
                page(up: up)
                if let el = find() { return el }
                if let near, let el = nudge(toward: near, find) { return el }
                let now = fingerprint()
                if now == last { break }
                last = now
            }
        }
        print("TOUR missing \(what)")
        return nil
    }

    /// Drags the list a little at a time until `el`, on screen but outside the band, is inside it and `find` finds it.
    func nudge(toward el: XCUIElement, _ find: () -> XCUIElement?) -> XCUIElement? {
        for _ in 0..<3 {
            guard el.exists else { return nil }
            let band = band()
            let midY = el.frame.midY
            guard !band.contains(midY), midY > band.lowerBound - 200, midY < band.upperBound + 200 else { return nil }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let to = from.withOffset(CGVector(dx: 0, dy: midY < band.lowerBound ? 150 : -150))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
            if let found = find() { return found }
        }
        return nil
    }

    /// Taps a button by label (see `reachable`), scrolling to it if need be.
    @discardableResult
    func tap(_ label: String, wait: TimeInterval = 1.5) -> Bool {
        let any = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        let above = { any.exists && any.frame.midY < self.band().lowerBound }
        guard let el = scrollTo(label, wait: wait, above: above, near: any, { reachable(label) }) else { return false }
        el.tap()
        return true
    }

    /// Opens a menu (a `Menu`, or a `Picker` drawn as one) and picks `item`. An element tap doesn't always open a
    /// SwiftUI menu in a form; a press at its leading edge does.
    @discardableResult
    func choose(_ item: String, from menu: String) -> Bool {
        guard let button = scrollTo(menu, { reachable(menu) }) else { return false }
        button.tap()
        // One that a tap reaches: the Kids screen's cards, under the menu, can have the same name.
        var el: XCUIElement?
        let find = {
            el = self.app.buttons.matching(NSPredicate(format: "label == %@", item)).allElementsBoundByIndex.first { $0.isHittable }
            return el != nil
        }
        for _ in 0..<3 where !wait(1.5, until: find) {
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).press(forDuration: 0.1)
        }
        guard find(), let el else { print("TOUR missing \(item) in \(menu)"); return false }
        el.tap()
        return true
    }

    func back() {
        guard appear(app.navigationBars.firstMatch, 3),
              let bar = app.navigationBars.allElementsBoundByIndex.last else { return print("TOUR no back button") }
        let named = bar.buttons["BackButton"]
        let b = named.exists ? named : bar.buttons.element(boundBy: 0)
        if appear(b, 3) { b.tap() } else { print("TOUR no back button") }
    }

    /// The parent's screens by name: Kids, where the app opens, and the tabs of the menu its gear opens. The menu's Kids
    /// tab closes it.
    static let tabs = ["Kids", "Alerts", "Places", "Settings"]

    func tab(_ name: String) {
        if !app.tabBars.firstMatch.exists {
            let kids = app.navigationBars["Kids"]
            appear(kids, name == "Kids" ? 5 : 2)
            // From a kid's screens, back up to the cards.
            for _ in 0..<5 where !kids.exists { back() }
            if name == "Kids" { return }
            let menu = kids.buttons["Menu"]
            if appear(menu) { menu.tap() } else { print("TOUR no menu button") }
        }
        let t = app.tabBars.buttons[name]
        if appear(t) { t.tap() } else { print("TOUR no tab \(name)") }
    }

    /// Turns single-phone test mode on (Welcome or Settings). A SwiftUI toggle flips from a tap on its inner switch.
    func enableTestMode() {
        let t = app.switches["Single-phone test mode"]
        guard scrollTo("Single-phone test mode", wait: 3, { inView(t, band()) ? t : nil }) != nil else { return }
        let on = { (t.value as? String) == "1" }
        for attempt in 0..<3 where !on() {
            if attempt == 0 { t.switches.firstMatch.tap() } else { t.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).press(forDuration: 0.3) }
            wait(1, until: on)
        }
        if !on() { print("TOUR test mode stayed off") }
    }

    /// Opens Test mode from parent Settings › You, turning test mode on if it's off. Settings may still be on Your
    /// phone from the last time.
    func openTestMode() {
        tab("Settings")
        if !app.navigationBars["Your phone"].exists { tap("You") }
        if !tap("Test mode") {
            enableTestMode()
            tap("Test mode")
        }
    }

    /// Replays the synthetic school day, on this phone only, for a new test kid "Leo" or for `kid`.
    func replay(onto kid: String?) {
        openTestMode()
        if kid == nil { snap("p-test") }
        tap("Replay tool")
        // The picker reads "Kid, New test kid"; "Kid" alone would match the Kids tab first.
        if let kid { choose(kid, from: "Kid,") } else { snap("p-replay") }
        tap("Replay")
        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Replayed'")).firstMatch
        if !appear(done, 30) { print("TOUR replay didn't finish") }
        back(); back()
    }

    /// Leo's Rules and health, from the Kids screen.
    func openLeo(_ row: String? = nil) {
        tab("Kids")
        tap("Leo")
        if let row { tap(row) }
    }

    /// Switches this phone to the kid's role, from parent Settings.
    func becomeKid() {
        openTestMode()
        tap("Kid")
        if !wait(10, until: { !app.tabBars.firstMatch.exists && app.navigationBars["ScreenThyme"].exists }) {
            print("TOUR kid home didn't open")
        }
    }

    // MARK: The tour

    /// Welcome, the parent role, Leo's replayed day with a rule's alerts, and a named place: what the others need.
    func test1Setup() {
        let welcome = app.switches["Single-phone test mode"]
        guard appear(welcome) else { return XCTFail("Start from a fresh install (Welcome)") }
        snap("welcome")
        enableTestMode()
        tap("Set up as parent")
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if appear(allow, 20) { snap("p-notif"); allow.tap() } else { print("TOUR no notifications prompt") }
        tab("Settings")
        snap("p-settings")
        replay(onto: nil)

        // An alert for Leo, then the same day again, so Alerts has alerts.
        openLeo("Rules and health")
        if choose("New app used", from: "Add alert") { tap("Save") }
        back(); back()
        replay(onto: "Leo")

        // The family's places come from Wife360, which the Simulator can't reach: sample ones stand in (`-addTestPlaces`).
        tab("Places")
        let home = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Home")).firstMatch
        if let home = scrollTo("the Home place", wait: 3, { inView(home, band()) ? home : nil }) {
            home.tap()
            snap("p-placeDetail")
            tap("Done")
        }
        // Below the map: a swipe on it would pan it instead of scrolling the list.
        for _ in 0..<3 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)),
                       withVelocity: .fast, thenHoldForDuration: 0.1)
        }
        snap("p-places")

        // A family policy with Games prohibited, for the mode below (and Settings › Policies). A second tap on the tab
        // goes back to its top, from the replay's screens.
        tab("Settings")
        tab("Settings")
        if tap("Policies") {
            if tap("Add policy"), appear(app.navigationBars["New policy"]) {
                if tap("Games") { tap("Prohibited") }
                back()
            }
            back()
        }

        // A scheduled policy (a mode, in the code) in Leo's schedule, at the place just named, with that policy, so the Kids card and Leo's day show one.
        openLeo("Rules and health")
        tap("Schedule")
        tap("Add scheduled policy")
        let modeName = app.textFields.firstMatch
        if appear(modeName) {
            modeName.tap()
            appear(app.keyboards.firstMatch, 15)
            modeName.typeText("Homework")
        }
        tap("Add a time")
        snap("p-modeTime")
        back()
        choose("At a place", from: "Applies")
        choose("Home", from: "Place")
        choose("New policy", from: "Policy")
        snap("p-mode")
        tap("Done")
        // A second one, so the list has two to put in order (Reorder shows from two).
        tap("Add scheduled policy")
        let secondName = app.textFields.firstMatch
        if appear(secondName) {
            secondName.tap()
            appear(app.keyboards.firstMatch, 15)
            secondName.typeText("Weekends")
        }
        tap("Add a time")
        back()
        tap("Done")
        // The same policy for Default, outside every mode, so the policy's Used by lists both.
        choose("New policy", from: "Policy")
        snap("p-schedule")
        tap("Save")
        tap("Save")
        wait(5) { !app.navigationBars.buttons["Revert"].exists }
        // Nothing unsaved and two scheduled policies: Reorder, then Done while moving them.
        if tap("Reorder") { snap("p-scheduleReorder"); tap("Done") }
    }

    /// One screen, to look at a change without the whole tour (Tools/ScreenMap/shot.sh): `SCREEN_TOUR_PATH` holds the
    /// taps from a fresh launch, separated by "/", each a tab's name or a button's label as `tap` finds it
    /// ("Kids/Leo/Day timeline"); a step "scroll" pages down instead, and "Add alert>New app used" picks from a menu. Saved as open.png.
    func testOpen() {
        guard let path = env["SCREEN_TOUR_PATH"] else { return print("TOUR no SCREEN_TOUR_PATH") }
        open(path)
        snap("open")
    }

    /// Every step of a screen's own tour (its "i", `Walkthrough`), to look at the spotlights: opens `SCREEN_TOUR_PATH` as
    /// testOpen does, starts the tour and saves each step as 1-step-01.png and on. More screens can follow, apart by "|":
    /// each opens from a fresh launch.
    func testWalkthrough() {
        guard let paths = env["SCREEN_TOUR_PATH"] else { return print("TOUR no SCREEN_TOUR_PATH") }
        for (i, path) in paths.split(separator: "|").map(String.init).enumerated() {
            if i > 0 { app.terminate(); app.launch() }
            open(path)
            walkThrough(path, saveAs: "\(i + 1)-step")
        }
    }

    func walkThrough(_ path: String, saveAs name: String) {
        guard tap("Tour this screen") else { return XCTFail("No tour button: \(path)") }
        for step in 1...30 {
            let next = app.buttons["Next"]
            guard appear(app.buttons["Exit tour"]) else { return XCTFail("The tour closed at step \(step): \(path)") }
            // The list may still be scrolling to the step's target.
            Thread.sleep(forTimeInterval: 0.5)
            snap(String(format: "%@-%02d", name, step))
            guard !next.exists else { next.tap(); continue }
            // The tour's Done: a sheet's own is at the top of the screen, and the tour takes a tap on it.
            let top = app.buttons["Exit tour"].frame.maxY
            app.buttons.matching(NSPredicate(format: "label == 'Done'")).allElementsBoundByIndex
                .first { $0.isHittable && $0.frame.minY > top }?.tap()
            break
        }
        if !wait(3, until: { !app.buttons["Exit tour"].exists }) { XCTFail("The tour didn't end: \(path)") }
    }

    func open(_ path: String) {
        for (i, step) in path.split(separator: "/").map(String.init).enumerated() {
            if step == "scroll" { page(); continue }
            // "Add alert>New app used": an item of a menu.
            if let menu = step.firstIndex(of: ">") { choose(String(step[step.index(after: menu)...]), from: String(step[..<menu])); continue }
            if i == 0 && Self.tabs.contains(step) || app.tabBars.buttons[step].exists { tab(step) } else { tap(step) }
        }
    }

    func test2Kids() {
        tab("Kids")
        snap("p-kids")
        tap("Leo")
        snap("p-kidDay")
        tap("Day timeline")
        let block = app.staticTexts["Roblox"].firstMatch
        let drawn = appear(block)
        snap("p-timeline")
        if drawn {
            block.tap()
            snap("p-popover")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        } else { print("TOUR missing a timeline block") }
        back()
        tap("Time by category")
        snap("p-categories")
        back()
        tap("Pickups and notifications")
        snap("p-pickups")
        back()
        // The day's Apps row ("Roblox, 1 h 5 min"), not the timeline's block.
        if tap("Roblox,") {
            snap("p-appDetails")
            back()
        }
        if tap("Home,") {
            snap("p-locationDay")
            back()
        }
        if tap("Raw location") {
            snap("p-rawLocation")
            back()
        }
    }

    func test3ScreenTime() {
        openLeo("Rules and health")
        snap("p-kidSettings")
        tap("Screen Time")
        tap("Add Downtime")
        snap("p-downtime")
        tap("Done")
        tap("Save")  // a change for Change history
        tap("Temporary")  // and its change back, still to come
        snap("p-save")
        tap("Save")
        wait(5) { !app.navigationBars.buttons["Revert"].exists }
        tap("Add limit")
        snap("p-limit")
        tap("Cancel")
        tap("Bedtime")
        tap("Some apps")
        tap("Included")
        snap("p-select")
        back()
        tap("Cancel")
        snap("p-policy")
        tap("Add list")
        snap("p-group")
        tap("Cancel")
        tap("Always Allowed")
        snap("p-allowed")
        back()
        tap("Blocked")
        snap("p-blocked")
        back()
        tap("Websites inside apps")
        snap("p-inAppSites")
        back()
        tap("Content & Privacy")
        snap("p-content")
        choose("Limit adult websites", from: "Websites")
        tap("Always allow")
        snap("p-domains")
        back()
        back()
        tap("Change history")
        snap("p-history")
    }

    func test4Rules() {
        openLeo("Rules and health")
        tap("Seen (")
        snap("p-apps")
        back()
        tap("Raw usage")
        snap("p-raw")
        back()
        if choose("Daily app use", from: "Add alert") {
            snap("p-rule")
            if tap("What") { snap("p-what"); back() }
            tap("Cancel")
        }
    }

    func test5Settings() {
        tab("Settings")
        tap("Bug reports")
        snap("p-issues")
        back()
        if tap("Policies") {
            // The policy test1Setup added (Games prohibited), used by Leo's Homework mode.
            // Its screen opens to its name field.
            if tap("New policy"), appear(app.textFields.firstMatch) {
                snap("p-familyPolicy")
                back()
            }
            snap("p-familyPolicies")
            back()
        }
        if tap("Categories") {
            snap("p-customCategories")
            back()
        }
        if tap("App names and icons") {
            snap("p-appNames")
            back()
        }
        tap("You")
        snap("p-myPhone")
        tap("Permissions")
        snap("p-perms")
        back()
        back()
        tap("Report a problem")
        if appear(app.navigationBars["Report a problem"]) { snap("p-report") }
        tap("Cancel")
        tab("Alerts")
        snap("p-alerts")
        // Bugs: the pretend GitHub's example issue, with a developer's reply.
        tap("Bugs")
        if tap("Sam"), appear(app.webViews.staticTexts["Replies"], 10) { snap("p-issue") }
    }

    func test6Kid() {
        becomeKid()
        snap("k-home")
        if tap("Apps") {
            snap("k-apps")
            back()
        }
        tap("Day timeline")
        snap("k-timeline")
        back()
        tap("Time by category")
        snap("k-categories")
        back()
        tap("Report a problem")
        snap("k-report")
        back()
        tap("Test mode")
        snap("k-test")
        back()
        tap("Debug")
        snap("k-debug")
        tap("Permissions")
        snap("k-perms")
        back()
        tap("Day timeline")
        snap("k-day")
        back()
        tap("Data access test")
        snap("k-s4")
        back()
        tap("Raw usage")
        snap("k-raw")
        back()
        tap("Places (location test)")
        snap("k-places")
        back()
        if tap("Export day as trace"), tap("Share") {
            // The share sheet fills in its rows after it opens.
            appear(app.otherElements["ActivityListView"])
            Thread.sleep(forTimeInterval: 1)
            snap("k-share")
        }
    }

    /// Leaves `json` at `path` in the App Group (SCREEN_TOUR_GROUP) for a kid's phone, then relaunches the app to read
    /// it, as when a block page opens ScreenThyme.
    func relaunchAsKid(leaving json: String, at path: String, appending: Bool = false) {
        // Still a parent's phone when test6Kid didn't run.
        wait(5) { app.navigationBars.firstMatch.exists }
        if app.navigationBars["Kids"].exists || app.tabBars.firstMatch.exists { becomeKid() }
        guard let group = env["SCREEN_TOUR_GROUP"] else { return XCTFail("SCREEN_TOUR_GROUP: the App Group's path") }
        let url = URL(fileURLWithPath: "\(group)/Library/ScreenThyme/\(path)")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if appending, let file = try? FileHandle(forWritingTo: url) {
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: Data(json.utf8))
            try? file.close()
        } else {
            try? Data(json.utf8).write(to: url)
        }
        app.terminate()
        app.launch()
    }

    var now: String {
        ISO8601DateFormatter.string(from: Date(), timeZone: .gmt, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
    }

    /// The app opens Ask for more time from a block page's request, which it takes if it's under a minute old.
    func test7AskSheet() {
        relaunchAsKid(leaving: "{\"at\":\"\(now)\"}", at: "ask.json")
        guard appear(app.navigationBars["Ask for more time"], 10) else {
            return XCTFail("No Ask for more time sheet: ask.json missing or over a minute old")
        }
        snap("k-ask")
        tap("Choose the app")
        // Apple's picker draws its list a moment after it opens.
        if !appear(app.staticTexts["All Apps & Categories"], 8) { print("TOUR Apple's picker stayed empty") }
        snap("k-choose")
    }

    /// Approve it yourself, under a request for more time waiting for an answer (made-up test data).
    func test8SelfApprove() {
        let ids = (0..<3).map { _ in UUID().uuidString }
        let request = "{\"at\":\"\(now)\",\"id\":\"\(ids[0])\",\"kidID\":\"\(ids[1])\",\"minutes\":30,"
            + "\"reason\":{\"downtime\":{\"_0\":\"\(ids[2])\"}}}\n"
        relaunchAsKid(leaving: request, at: "Outbox/requests.jsonl", appending: true)
        guard tap("Can't reach a parent?", wait: 5) else { return XCTFail("No waiting request: requests.jsonl missing or not today's") }
        guard appear(app.navigationBars["Approve it yourself"]) else { return XCTFail("No Approve it yourself sheet") }
        snap("k-selfApprove")
    }
}
