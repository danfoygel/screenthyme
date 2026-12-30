import BugFilerUI
import SwiftUI
import UIKit

/// The "i" beside each screen's bug button, as in Wife360: a guided tour of that screen. A dimmed overlay blocks the screen, cuts a
/// spotlight round one control or area at a time and explains it, with Back, Next and Exit. The tours themselves are in
/// `Walkthroughs.swift`; the card's More help opens the screen's written help (`ScreenHelp`). Screens mark what a step points at:
/// - `.walkthroughTarget(name)` on one view: the spotlight goes round it, and the screen scrolls to it when it's off
///   screen.
/// - A title bar button needs no mark: a step's target is its label, `WalkthroughStep.bar("Menu")`.
/// - `WalkthroughRows(name) { … }` round several list rows (inside their `Section`, or in place of a `Group`): it
///   marks each row, and the spotlight goes round all of them that show. `.walkthroughArea(name)` marks one row as part
///   of an area. Put `.walkthroughScrollAnchor(name)` on one of those rows (the first) so the screen can scroll to the
///   area; an id on every row would give the list duplicate ids.
///   Never put a mark on a `Section`, `ForEach` or `Group` itself: its geometry modifier makes them one view, so a
///   list draws the whole section as one cell, header and all.
struct WalkthroughStep: Hashable {
    /// What this step points at. Nil, or a target that can't be found (not on this screen, or in a list the screen
    /// couldn't scroll), shows the step as a card in the middle of the screen.
    var target: String?
    var title: String
    var text: String
    /// Leave the step out when its target isn't on screen as the tour starts: only for controls that come and go at the
    /// top of a screen (a banner, the Kids screen's bell). Below the fold the screen hasn't built them yet, so screens
    /// leave such steps out themselves (`Walkthroughs.kidDay(…)`, say).
    var onlyIfShown = false

    /// A target for the title bar's buttons with these labels. UIKit draws them, so SwiftUI's geometry can't place a mark
    /// on them.
    static func bar(_ labels: String...) -> String { barPrefix + labels.joined(separator: "|") }
    fileprivate static let barPrefix = "bar:"

    init(_ title: String, _ text: String, target: String? = nil, onlyIfShown: Bool = false) {
        self.title = title
        self.text = text
        self.target = target
        self.onlyIfShown = onlyIfShown
    }
}

/// The running tour, and where each target is on screen (window coordinates).
@MainActor @Observable
final class Walkthrough {
    static let shared = Walkthrough()

    private(set) var steps: [WalkthroughStep] = []
    private(set) var index = 0
    /// Opens the touring screen's written help, once the tour has gone.
    @ObservationIgnored private var openHelp: () -> Void = {}
    /// Set as the overlay comes up and cleared as it goes, so it fades in and out.
    var showing = false

    /// One view marked with a target name. An area (`WalkthroughRows`) marks each of its rows, so a name can have
    /// several; its spotlight is round all of them that are showing.
    private struct Mark {
        var frame: CGRect = .null
        var shown = false
    }

    @ObservationIgnored private var marks: [String: [UUID: Mark]] = [:]
    /// Bumped when a target the overlay is showing moves, so only the overlay redraws.
    private(set) var layoutVersion = 0

    /// The step's target needs scrolling into view. Every `.walkthrough` screen watches this and scrolls its own lists
    /// to the anchor; only the screen that has it moves.
    struct ScrollRequest: Equatable {
        let target: String
        let serial: Int
        /// How far down the screen the target goes: a third of the way, which leaves room for the card under it.
        var y = 0.3
    }

    private(set) var scrollRequest: ScrollRequest?
    /// Bumped by each start, so a fade-out still finishing doesn't clear a tour started during it.
    @ObservationIgnored private var generation = 0

    var step: WalkthroughStep? { steps.indices.contains(index) ? steps[index] : nil }

    /// Where `name` is on screen now, or nil when it isn't showing.
    func frame(_ name: String?) -> CGRect? {
        guard let name else { return nil }
        if name.hasPrefix(WalkthroughStep.barPrefix) {
            return WalkthroughWindow.barButtons(name.dropFirst(WalkthroughStep.barPrefix.count).split(separator: "|").map(String.init))
        }
        guard let marks = marks[name] else { return nil }
        let screen = WalkthroughWindow.bounds
        // Each mark that's showing and mostly on screen (not scrolled away).
        let frames = marks.values.filter(\.shown).map(\.frame).filter { !$0.isNull }.compactMap { frame -> CGRect? in
            let visible = frame.intersection(screen)
            // An empty container (no banners, say) is a sliver: not something to point at.
            guard !visible.isNull, visible.width >= 10, visible.height >= 10 else { return nil }
            return visible.height >= min(24, frame.height * 0.5) ? visible : nil
        }
        guard let first = frames.first else { return nil }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Whether `name` is clear of the bars at the top and bottom, as far as its height allows. Not built yet (a list row
    /// below the fold), scrolled away or under a bar: no.
    private func inView(_ name: String) -> Bool {
        let frames = (marks[name] ?? [:]).values.filter { $0.shown && !$0.frame.isNull && $0.frame.width >= 10 && $0.frame.height >= 10 }
        guard let first = frames.first?.frame else { return false }
        let frame = frames.dropFirst().reduce(first) { $0.union($1.frame) }
        let insets = WalkthroughWindow.safeAreaInsets
        // Room for a navigation bar at the top and a tab bar at the bottom.
        let clear = WalkthroughWindow.bounds.inset(by: UIEdgeInsets(top: insets.top + 50, left: 0, bottom: insets.bottom + 50, right: 0))
        guard frame.minY >= clear.minY else { return false }
        // Taller than the room there is: its top showing is enough.
        return frame.maxY <= clear.maxY || frame.height > clear.height && frame.minY < clear.midY
    }

    private func scrollIfNeeded() {
        guard let target = step?.target, !target.hasPrefix(WalkthroughStep.barPrefix), !inView(target) else { return }
        scrollRequest = ScrollRequest(target: target, serial: (scrollRequest?.serial ?? 0) + 1)
    }

    func start(_ tour: [WalkthroughStep], openHelp: @escaping () -> Void) {
        let steps = tour.filter { !$0.onlyIfShown || frame($0.target) != nil }
        guard !steps.isEmpty, !showing else { return }
        generation += 1
        // A text field's keyboard would cover the card.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        self.steps = steps
        self.openHelp = openHelp
        index = 0
        WalkthroughWindow.show()
        withAnimation(.easeOut(duration: 0.2)) { showing = true }
        scrollIfNeeded()
    }

    func next() {
        guard index + 1 < steps.count else { end(); return }
        withAnimation(.snappy) { index += 1 }
        scrollIfNeeded()
    }

    func back() {
        guard index > 0 else { return }
        withAnimation(.snappy) { index -= 1 }
        scrollIfNeeded()
    }

    func end() {
        guard showing else { return }
        // The screen takes taps again at once, not after the fade.
        WalkthroughWindow.passTouchesThrough()
        let generation = generation
        withAnimation(.easeIn(duration: 0.15)) { showing = false } completion: {
            guard generation == self.generation else { return }
            self.steps = []
            self.index = 0
            self.openHelp = {}
            WalkthroughWindow.hide()
        }
    }

    /// Ends the tour and opens the screen's written help.
    func moreHelp() {
        let openHelp = openHelp
        end()
        openHelp()
    }

    // MARK: Targets

    fileprivate func moved(_ name: String, _ id: UUID, to frame: CGRect) {
        guard marks[name, default: [:]][id, default: Mark()].frame != frame else { return }
        marks[name, default: [:]][id, default: Mark()].frame = frame
        changed(name)
    }

    fileprivate func shown(_ name: String, _ id: UUID, _ shown: Bool) {
        marks[name, default: [:]][id, default: Mark()].shown = shown
        changed(name)
    }

    private func changed(_ name: String) {
        if step?.target == name { layoutVersion &+= 1 }
    }
}

extension View {
    /// Names this one view for a walkthrough step to point at, and to scroll to. Nil marks nothing (for marking just
    /// one row of a list). Only one view on a screen may have a name: for several, use `walkthroughArea`.
    func walkthroughTarget(_ name: String?) -> some View {
        modifier(WalkthroughMark(name: name)).walkthroughScrollAnchor(name)
    }

    /// Names this one view as part of an area: a step's spotlight goes round all the views with the name. For a run of
    /// list rows use `WalkthroughRows`; never put this on a `Section`, `ForEach` or `Group` (see the top of the file).
    func walkthroughArea(_ name: String?) -> some View {
        modifier(WalkthroughMark(name: name))
    }

    /// The row a screen scrolls to for `name` (an area's first row). Nil does nothing.
    func walkthroughScrollAnchor(_ name: String?) -> some View {
        modifier(WalkthroughAnchorModifier(name: name))
    }

    /// Adds the "i" button to the navigation bar, beside the bug button (`.bugButton()`, just after this), which runs
    /// `tour`, and scrolls this screen's lists to each step's target. `help` is what the tour's More help opens.
    func walkthrough(_ tour: @autoclosure @escaping () -> [WalkthroughStep], help: ScreenHelp) -> some View {
        modifier(WalkthroughScreen(tour: tour, help: help))
    }
}

/// Several list rows that a step points at together: each row is marked with `name` on its own, so the list still
/// sees separate rows (a mark on the `Section` would make it one cell). Goes inside a `Section`, round its rows, or in
/// place of a `Group`; rows from a `ForEach` or an `if` inside count one by one. Nil marks nothing. Put
/// `.walkthroughScrollAnchor(name)` on the first row so the screen can scroll to it.
struct WalkthroughRows<Content: View>: View {
    let name: String?
    let content: Content

    init(_ name: String?, @ViewBuilder content: () -> Content) {
        self.name = name
        self.content = content()
    }

    var body: some View {
        if name != nil {
            ForEach(subviews: content) { row in
                row.walkthroughArea(name)
            }
        } else {
            content
        }
    }
}

/// A titled list section that a step points at: `WalkthroughRows` for its rows, and the screen scrolls to its title.
struct WalkthroughSection<Content: View>: View {
    let title: String
    let name: String
    let content: Content

    init(_ title: String, _ name: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.name = name
        self.content = content()
    }

    var body: some View {
        Section {
            WalkthroughRows(name) { content }
        } header: {
            Text(title).walkthroughScrollAnchor(name)
        }
    }
}

/// A scroll anchor's id: one that nothing else in a list would use.
private struct WalkthroughAnchor: Hashable {
    let name: String
}

private struct WalkthroughMark: ViewModifier {
    let name: String?

    /// Measured by a clear view behind the content: on the content itself, the geometry modifier would drop what a list
    /// row says about itself (`listRowBackground`, `swipeActions`).
    func body(content: Content) -> some View {
        content.background { WalkthroughProbe(name: name) }
    }
}

private struct WalkthroughProbe: View {
    let name: String?
    @State private var id = UUID()
    @State private var isShown = false

    /// No `if` on the name: a list's first row, marked, loses the name when another becomes the first.
    var body: some View {
        Color.clear
            .onGeometryChange(for: CGRect.self) { [name] in name == nil ? .null : $0.frame(in: .global) } action: { frame in
                if let name { Walkthrough.shared.moved(name, id, to: frame) }
            }
            .onAppear {
                isShown = true
                if let name { Walkthrough.shared.shown(name, id, true) }
            }
            .onDisappear {
                isShown = false
                if let name { Walkthrough.shared.shown(name, id, false) }
            }
            .onChange(of: name) { old, new in
                if let old { Walkthrough.shared.shown(old, id, false) }
                if let new { Walkthrough.shared.shown(new, id, isShown) }
            }
    }
}

private struct WalkthroughAnchorModifier: ViewModifier {
    let name: String?

    func body(content: Content) -> some View {
        if let name { content.id(WalkthroughAnchor(name: name)) } else { content }
    }
}

private struct WalkthroughScreen: ViewModifier {
    let tour: () -> [WalkthroughStep]
    let help: ScreenHelp
    @State private var showingHelp = false

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        // Built when tapped, so it can depend on what the screen shows then.
                        Button { Walkthrough.shared.start(tour()) { showingHelp = true } } label: { Image(systemName: "info.circle") }
                            .accessibilityLabel("Tour this screen")
                    }
                }
                .sheet(isPresented: $showingHelp) {
                    NavigationStack { ScreenHelpView(help: help) }
                        .presentationDetents([.medium, .large])
                }
                .onChange(of: Walkthrough.shared.scrollRequest) { _, request in
                    guard let request else { return }
                    withAnimation { proxy.scrollTo(WalkthroughAnchor(name: request.target), anchor: UnitPoint(x: 0.5, y: request.y)) }
                }
        }
    }
}

// MARK: The overlay

/// A window over the app's own, so the tour covers sheets and navigation bars too and nothing under it takes a tap.
@MainActor
enum WalkthroughWindow {
    private static var window: UIWindow?
    /// The app's own window, under the overlay: a tap on the overlay makes that the key one.
    private static weak var appWindow: UIWindow?

    static var bounds: CGRect {
        window?.bounds ?? scene?.screen.bounds ?? CGRect(x: 0, y: 0, width: 390, height: 844)
    }

    static var safeAreaInsets: UIEdgeInsets {
        (appWindow ?? scene?.keyWindow)?.safeAreaInsets ?? .zero
    }

    private static var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    /// Where the front title bar's buttons with these labels are, together; nil when it has none of them.
    static func barButtons(_ labels: [String]) -> CGRect? {
        guard let window = window == nil ? scene?.keyWindow : appWindow else { return nil }
        var frames: [CGRect] = []
        func search(_ view: UIView) {
            if let bar = view as? UINavigationBar, let item = bar.topItem, !bar.isHidden {
                var found: [CGRect] = []
                let groups = item.leadingItemGroups + item.trailingItemGroups
                for button in groups.flatMap(\.barButtonItems) + (item.leftBarButtonItems ?? []) + (item.rightBarButtonItems ?? []) {
                    guard labels.contains(button.title ?? "") || labels.contains(button.accessibilityLabel ?? ""),
                          let frame = button.frame(in: window), frame.width > 0 else { continue }
                    found.append(frame)
                }
                // A sheet's bar comes after those under it.
                if !found.isEmpty { frames = found }
            }
            view.subviews.forEach(search)
        }
        search(window)
        return frames.first.map { frames.dropFirst().reduce($0) { $0.union($1) } }
    }

    static func show() {
        // Still fading out from the last tour.
        if let window {
            window.isUserInteractionEnabled = true
            return
        }
        guard let scene else { return }
        appWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        let host = UIHostingController(rootView: WalkthroughOverlay())
        host.view.backgroundColor = .clear
        host.view.accessibilityViewIsModal = true
        window.rootViewController = host
        window.isHidden = false
        self.window = window
    }

    static func passTouchesThrough() {
        window?.isUserInteractionEnabled = false
    }

    static func hide() {
        window?.isHidden = true
        window = nil
    }
}

private struct WalkthroughOverlay: View {
    @State private var tour = Walkthrough.shared
    @AccessibilityFocusState private var titleFocused: Bool

    private let margin: CGFloat = 16
    /// Room round the spotlit target.
    private let pad: CGFloat = 6
    private let arrowSize = CGSize(width: 22, height: 11)
    /// White in light mode; in dark mode a raised grey, which stands out from the dimmed black.
    private static let cardColor = Color(uiColor: .tertiarySystemBackground)

    var body: some View {
        GeometryReader { geometry in
            let bounds = CGRect(origin: .zero, size: geometry.size)
            let _ = tour.layoutVersion
            let spot = tour.frame(tour.step?.target).map { $0.insetBy(dx: -pad, dy: -pad) }
            ZStack(alignment: .topLeading) {
                // Takes every tap, the spotlit area's included: the tour explains the screen, it doesn't drive it.
                Color.clear.contentShape(Rectangle())
                    .onTapGesture {}
                Spotlight(hole: spot)
                    .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)
                if let spot {
                    RoundedRectangle(cornerRadius: Spotlight.cornerRadius(spot))
                        .stroke(.white, lineWidth: 2)
                        .frame(width: spot.width, height: spot.height)
                        .offset(x: spot.minX, y: spot.minY)
                        .allowsHitTesting(false)
                }
                if let step = tour.step {
                    callout(step, spot: spot, in: bounds)
                }
            }
        }
        .ignoresSafeArea()
        .opacity(tour.showing ? 1 : 0)
        .onChange(of: tour.index) { titleFocused = true }
        .accessibilityAction(.escape) { tour.end() }
    }

    /// The card goes on the side of the spotlight with more room, with an arrow to it; with no spotlight (or no room
    /// either side) it sits in the middle or at the bottom.
    @ViewBuilder
    private func callout(_ step: WalkthroughStep, spot: CGRect?, in bounds: CGRect) -> some View {
        let roomAbove = (spot?.minY ?? 0) - 60
        let roomBelow = bounds.height - (spot?.maxY ?? bounds.height) - 50
        let minimum: CGFloat = 190
        if let spot, max(roomAbove, roomBelow) >= minimum {
            let below = roomBelow >= roomAbove
            VStack(spacing: 0) {
                if below { arrow(pointing: .up, at: spot.midX, width: bounds.width) }
                card(step)
                if !below { arrow(pointing: .down, at: spot.midX, width: bounds.width) }
            }
            .padding(.horizontal, margin)
            .padding(.top, below ? spot.maxY + 4 : 0)
            .padding(.bottom, below ? 0 : bounds.height - spot.minY + 4)
            .frame(width: bounds.width, height: bounds.height, alignment: below ? .top : .bottom)
        } else {
            card(step)
                .padding(.horizontal, margin)
                .padding(.bottom, spot == nil ? 0 : 40)
                .frame(width: bounds.width, height: bounds.height, alignment: spot == nil ? .center : .bottom)
        }
    }

    private enum Direction { case up, down }

    private func arrow(pointing direction: Direction, at x: CGFloat, width: CGFloat) -> some View {
        // Kept within the card's rounded corners.
        let inset = margin + 20 + arrowSize.width / 2
        let center = min(max(x, inset), width - inset)
        return ArrowShape(up: direction == .up)
            .fill(Self.cardColor)
            .frame(width: arrowSize.width, height: arrowSize.height)
            .padding(.leading, center - margin - arrowSize.width / 2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card(_ step: WalkthroughStep) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(step.title).font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($titleFocused)
                Spacer(minLength: 8)
                Button { tour.end() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Exit tour")
            }
            Text(step.text).font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Button { tour.moreHelp() } label: {
                Label("More help", systemImage: "questionmark.circle").font(.footnote)
            }
            .accessibilityHint("Ends the tour and opens this screen's help")
            HStack {
                Button("Back") { tour.back() }
                    .disabled(tour.index == 0)
                    .opacity(tour.index == 0 ? 0 : 1)
                Spacer()
                Text("\(tour.index + 1) of \(tour.steps.count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button(tour.index + 1 == tour.steps.count ? "Done" : "Next") { tour.next() }
                    .bold()
            }
            .padding(.top, 2)
        }
        .padding(16)
        .frame(maxWidth: 500, alignment: .leading)
        .background(Self.cardColor, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        .frame(maxWidth: .infinity)
        .id(tour.index)
        .transition(.opacity)
    }
}

/// The dimmed screen with a rounded hole round the target.
private struct Spotlight: Shape {
    var hole: CGRect?

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        if let hole {
            let radius = Self.cornerRadius(hole)
            path.addRoundedRect(in: hole, cornerSize: CGSize(width: radius, height: radius))
        }
        return path
    }

    /// A round button gets a round spotlight; anything bigger a rounded rectangle.
    static func cornerRadius(_ rect: CGRect) -> CGFloat {
        max(rect.width, rect.height) <= 72 ? min(rect.width, rect.height) / 2 : 12
    }
}

private struct ArrowShape: Shape {
    let up: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if up {
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        path.closeSubpath()
        return path
    }
}
