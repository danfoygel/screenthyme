import SwiftUI
import ThymeCore

/// The day as a calendar: hours top to bottom, each app's blocks drawn like events. Blocks that overlap sit side by
/// side in swim lanes (`CalendarLayout`). Long stretches with nothing drawn are cut out of the tape
/// (`CalendarAxis`). The line beside the hours says how well each stretch is placed (`Coverage`): use the check-ins
/// don't place is drawn dashed, at a best guess. The day's events (`DayEvent`) are marked at their moment, labelled at
/// the right.
struct UsageCalendar: View {
    let timeline: DayTimeline
    let items: [UUID: TrackedItem]
    let dayStart: Date
    var events: [DayEvent] = []
    /// Names the limits and Downtime windows events were for.
    var policy: Policy?
    var showWebsites = false
    /// Leaves out blocks with under `shortUse` of use (after joining short pauses): brief switches between apps.
    var hideShort = true
    /// Points per hour; pinching changes it.
    @Binding var scale: Double

    /// Up to 64 points a minute, so a minute's lanes are tall enough to read.
    static let scales: ClosedRange<Double> = 30...3840
    static let shortUse = CalendarLayout.shortUse

    @State private var selected: CalendarPiece?
    @State private var selectedEvent: DayEvent?
    @State private var position = ScrollPosition(edge: .top)
    @State private var geometry: ScrollGeometry?
    /// On opening and on changing days; the jump waits until the scroll view has a size.
    @State private var jumpPending = true
    /// While pinching. Gesture state, so a pinch that's cancelled can't leave a stale anchor for the next one.
    @GestureState private var pinch: Pinch?
    /// The pinch already scrolled to keep its spot in place; the scale change it commits needn't.
    @State private var pinched = false

    private struct Pinch: Equatable {
        var magnification: Double
        /// The time under the fingers when the pinch began, and its height on screen.
        var anchor: Date
        var screenY: CGFloat
    }

    private var visible: CGRect { geometry?.visibleRect ?? .zero }

    /// Points per hour, as drawn.
    private var hourHeight: Double { pinch.map { Self.clamp(scale * $0.magnification) } ?? scale }

    private static func clamp(_ scale: Double) -> Double {
        min(max(scale, scales.lowerBound), scales.upperBound)
    }

    private let gutter: CGFloat = 52
    /// Above the first hour line, so its label isn't cut off.
    private let inset: CGFloat = 8
    /// The shortest a piece is drawn: shorter ones would vanish.
    private let minHeight: CGFloat = 2
    private let eventLabelHeight: CGFloat = 20

    var body: some View {
        let blocks = blocks
        let axis = makeAxis(for: blocks, scale: hourHeight)
        let placed = CalendarLayout.place(blocks)
        ScrollView {
            ZStack(alignment: .topLeading) {
                ticks(axis)
                coverageLine(axis)
                GeometryReader { proxy in
                    let width = proxy.size.width - gutter - 8
                    ForEach(placed) { piece in
                        event(piece, axis: axis, width: width)
                    }
                    eventMarkers(axis, width: width)
                }
                ForEach(axis.breaks, id: \.interval) { tapeBreak($0) }
                nowLine(axis)
            }
            .frame(height: axis.height + inset * 2)
            .padding(.trailing, 8)
        }
        .scrollPosition($position)
        // On the scroll view, not its content, so the pinch's location is on screen (on the content it moves with
        // the scrolling). Scrolling stops while pinching: a pan or a fling under the fingers would fight the anchor.
        .simultaneousGesture(magnify)
        .scrollDisabled(pinch != nil)
        .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, new in
            geometry = new
            jumpIfReady()
        }
        .onAppear(perform: jump)
        .onChange(of: dayStart, jump)
        // Pinching keeps the time under the fingers in place; when it ends (or is cancelled), at the scale it leaves.
        .onChange(of: pinch) { old, new in
            if let pinch = new ?? old { scroll(to: pinch.anchor, screenY: pinch.screenY, scale: hourHeight) }
        }
        // Zooming with the buttons keeps the time in the middle of the screen where it was.
        .onChange(of: scale) { old, new in
            if pinched {
                pinched = false
                return
            }
            let middle = makeAxis(for: blocks, scale: old).date(at: visible.midY - inset)
            scroll(to: middle, screenY: visible.height / 2, scale: new)
        }
        .overlay {
            if blocks.isEmpty && timeline.coverage.isEmpty && events.isEmpty {
                ContentUnavailableView("No use recorded", systemImage: "calendar")
            }
        }
    }

    private var blocks: [UsageBlock] {
        CalendarLayout.visible(timeline.blocks.filter { showWebsites || items[$0.itemID]?.kind != .domain },
                               minimum: hideShort ? Self.shortUse : 0)
    }

    private var day: DateInterval {
        DateInterval(start: dayStart, end: Calendar.current.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart.addingTimeInterval(86400))
    }

    /// Keeps the blocks drawn, the events and the current time; cuts the rest where it's long.
    private func makeAxis(for blocks: [UsageBlock], scale: Double) -> CalendarAxis {
        let now = Date()
        let keep = blocks.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
            + events.map { DateInterval(start: $0.at, duration: 0) }
            + (day.contains(now) ? [DateInterval(start: now, duration: 0)] : [])
        return CalendarAxis(day: day, scale: scale, keep: keep)
    }

    /// Scrolls so `date` sits `screenY` points down the screen, as far as the content allows.
    private func scroll(to date: Date, screenY: CGFloat, scale: Double) {
        let axis = makeAxis(for: blocks, scale: scale)
        let bottom = max(0, axis.height + inset * 2 + (geometry?.contentInsets.bottom ?? 0) - visible.height)
        position.scrollTo(y: min(max(0, axis.y(date) + inset - screenY), bottom))
    }

    private func jump() {
        jumpPending = true
        jumpIfReady()
    }

    /// Today, to the current time, two thirds down the screen so the use before it shows; another day, to a little
    /// before its first use.
    private func jumpIfReady() {
        guard jumpPending, visible.height > 0 else { return }
        jumpPending = false
        let now = Date()
        if day.contains(now) {
            scroll(to: now, screenY: visible.height * 2 / 3, scale: hourHeight)
            return
        }
        let first = (blocks.map(\.start) + events.map(\.at)).min() ?? timeline.coverage.first { $0.coverage != .quiet }?.start
            ?? dayStart.addingTimeInterval(8 * 3600)
        scroll(to: first, screenY: 80, scale: hourHeight)
    }

    /// Pinching stretches or squeezes the time axis around the fingers.
    private var magnify: some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, pinch, _ in
                let screenY = pinch?.screenY ?? value.startLocation.y
                let anchor = pinch?.anchor
                    ?? makeAxis(for: blocks, scale: scale).date(at: visible.minY + screenY - inset)
                pinch = Pinch(magnification: value.magnification, anchor: anchor, screenY: screenY)
            }
            .onEnded { value in
                let new = Self.clamp(scale * value.magnification)
                if new != scale {
                    pinched = true
                    scale = new
                }
            }
    }

    /// The time labels and their lines: hours, and minutes as far as there's room.
    private func ticks(_ axis: CalendarAxis) -> some View {
        ForEach(axis.ticks(spacing: 24), id: \.self) { tick in
            let isHour = Calendar.current.component(.minute, from: tick) == 0
            HStack(alignment: .center, spacing: 6) {
                Group {
                    if tick == axis.day.end {
                        Text("")
                    } else if isHour {
                        Text(tick.formatted(.dateTime.hour()))
                    } else {
                        Text(Self.minuteFormat.string(from: tick))
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: gutter - 6, alignment: .trailing)
                Rectangle().fill(.separator.opacity(isHour ? 1 : 0.4)).frame(height: 0.5)
            }
            .frame(height: 16)
            .offset(y: axis.y(tick) + inset - 8)
        }
    }

    /// "2:15" (or "14:15"): the locale's own hour pattern, without AM/PM. Formatting with the AM/PM omitted pads the
    /// hour to "02:15" on some phones.
    static let minuteFormat: DateFormatter = {
        let formatter = DateFormatter()
        let pattern = DateFormatter.dateFormat(fromTemplate: "jmm", options: 0, locale: .current) ?? "h:mm"
        formatter.dateFormat = pattern.replacingOccurrences(of: "a", with: "").trimmingCharacters(in: .whitespaces)
        return formatter
    }()

    /// A stretch cut out of the tape: torn edges, and what was cut.
    private func tapeBreak(_ segment: CalendarAxis.Segment) -> some View {
        let interval = segment.interval
        let blind = timeline.coverage.contains {
            $0.coverage == .blind && $0.start < interval.end && $0.end > interval.start
        }
        let minutes = Int((interval.duration / 60).rounded())
        return ZStack {
            TornTape().fill(Color(uiColor: .secondarySystemBackground))
            TornTape(edgesOnly: true).stroke(.separator, lineWidth: 1)
            HStack(spacing: 4) {
                Text("\(Format.time(interval.start))–\(Format.time(interval.end))")
                Text("·")
                Text(blind ? "\(Format.minutes(minutes)), no check-ins" : Format.minutes(minutes))
            }
            .font(.caption2)
            .foregroundStyle(blind ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            .lineLimit(1)
        }
        .frame(height: segment.height)
        .offset(y: segment.top + inset)
        .allowsHitTesting(false)
    }

    private func coverageLine(_ axis: CalendarAxis) -> some View {
        ForEach(Array(timeline.coverage.enumerated()), id: \.offset) { _, span in
            Rectangle()
                .fill(Self.color(for: span.coverage))
                .frame(width: 3, height: max(1, axis.y(span.end) - axis.y(span.start)))
                .offset(x: gutter - 1, y: axis.y(span.start) + inset)
        }
    }

    static func color(for coverage: Coverage) -> Color {
        switch coverage {
        case .placed: .green
        case .quiet: .gray.opacity(0.5)
        case .blind: .red
        case .burst: .yellow
        }
    }

    @ViewBuilder
    private func nowLine(_ axis: CalendarAxis) -> some View {
        let now = Date()
        if day.contains(now) {
            HStack(spacing: 0) {
                Circle().fill(.red).frame(width: 7, height: 7)
                Rectangle().fill(.red).frame(height: 1)
            }
            .offset(x: gutter - 3.5, y: axis.y(now) + inset - 3.5)
            .allowsHitTesting(false)
        }
    }

    private func event(_ piece: CalendarPiece, axis: CalendarAxis, width: CGFloat) -> some View {
        let block = piece.block
        let column = width / CGFloat(piece.columns)
        // A point of space below each block, as between events in a calendar.
        let height = max(minHeight, axis.y(block.end) - axis.y(block.start) - 1)
        // A browser's or web app's block goes by the website it showed.
        let color = Self.color(for: block.site ?? block.itemID)
        let shape = RoundedRectangle(cornerRadius: 4)
        return ZStack(alignment: .topLeading) {
            shape.fill(color.opacity(0.12 + 0.28 * block.intensity))
            // Use the phone's in-use minutes don't place: its time is a guess, so dashed.
            if block.somewhereIn != nil {
                shape.strokeBorder(color, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
            if height >= 14 {
                VStack(alignment: .leading, spacing: 1) {
                    // The icon when it leaves room for a short name beside it.
                    ItemName(item: items[block.site ?? block.itemID], showIcon: height >= 36 && column >= 100)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if height >= 32 {
                        Text(([Format.time(block.start), duration(block)] + [browser(block)].compactMap(\.self))
                                .joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.leading, 4)
                .padding(.trailing, 3)
                .padding(.vertical, height >= 32 ? 2 : 0)
            }
        }
        .clipShape(shape)
        .frame(width: max(4, column - 2), height: height, alignment: .topLeading)
        .contentShape(.rect)
        .onTapGesture { selected = piece }
        .popover(isPresented: Binding(get: { selected == piece }, set: { if !$0 { selected = nil } })) {
            detail(block).presentationCompactAdaptation(.popover)
        }
        .offset(x: gutter + 4 + column * CGFloat(piece.column), y: axis.y(block.start) + inset)
    }

    /// The browser a block named after its site was in; nil for a web app's, which is only ever the site.
    private func browser(_ block: UsageBlock) -> String? {
        guard block.site != nil, let app = items[block.itemID], app.identifier != BuiltInApps.webApp else { return nil }
        return app.nickname ?? AppCatalog.shared.entries[app.identifier]?.name ?? app.displayName
    }

    private func duration(_ block: UsageBlock) -> String {
        block.seconds < 60 ? "\(Int(block.seconds.rounded())) s" : Format.minutes(Int((block.seconds / 60).rounded()))
    }

    private func detail(_ block: UsageBlock) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ItemName(item: items[block.site ?? block.itemID]).font(.headline)
            Text("\(Format.time(block.start))–\(Format.time(block.end))").monospacedDigit()
            if let browser = browser(block) {
                Text("In \(browser). This site's time matches the browser's.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if block.site != nil {
                Text("Used in a Home Screen web app. Apple doesn't say which site a web app shows, but this site's time matches it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("\(duration(block)) of use")
            if let window = block.somewhereIn {
                Text("Sometime between \(Format.time(window.start)) and \(Format.time(window.end)): the phone's check-ins don't say when.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if block.intensity < 0.95 {
                Text("In use for \(Int((block.intensity * 100).rounded()))% of this stretch, alongside other apps.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding()
        .frame(idealWidth: 260)
    }

    /// Each event: a dashed line across at its moment, and its label at the right, pushed down where labels would
    /// overlap.
    private func eventMarkers(_ axis: CalendarAxis, width: CGFloat) -> some View {
        let lines = events.map { axis.y($0.at) + inset }
        let labels = DayEvents.spread(lines, spacing: eventLabelHeight + 2)
        return ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
            let style = Self.style(for: event)
            Path { path in
                path.move(to: CGPoint(x: gutter + 4, y: lines[index]))
                path.addLine(to: CGPoint(x: gutter + 4 + width, y: lines[index]))
            }
            .stroke(style.color.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .allowsHitTesting(false)
            eventLabel(event, style: style)
                .frame(maxWidth: width * 0.75, alignment: .trailing)
                .frame(width: width, alignment: .trailing)
                .offset(x: gutter + 4, y: labels[index] - eventLabelHeight / 2)
        }
    }

    private func eventLabel(_ event: DayEvent, style: (symbol: String, color: Color)) -> some View {
        HStack(spacing: 4) {
            Image(systemName: style.symbol).foregroundStyle(style.color)
            Text(event.title).lineLimit(1)
        }
        .font(.caption2.weight(.medium))
        .padding(.horizontal, 7)
        .frame(height: eventLabelHeight)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(style.color.opacity(0.6), lineWidth: 1))
        .contentShape(Capsule())
        .onTapGesture { selectedEvent = event }
        .popover(isPresented: Binding(get: { selectedEvent == event }, set: { if !$0 { selectedEvent = nil } })) {
            eventDetail(event, style: style).presentationCompactAdaptation(.popover)
        }
    }

    static func style(for event: DayEvent) -> (symbol: String, color: Color) {
        switch event.kind {
        case .limitReached: ("hourglass", .orange)
        case .extraMinute: ("timer", .blue)
        case .asked: ("hand.raised.fill", .purple)
        case let .answered(grant, _):
            grant.isSelfApproved ? ("exclamationmark.triangle.fill", .orange)
                : grant.approved ? ("checkmark.circle.fill", .green) : ("xmark.circle.fill", .red)
        case .changed: ("pencil.circle.fill", .blue)
        case .ended: ("stop.circle.fill", .gray)
        case .alert: ("bell.fill", .red)
        }
    }

    private func eventDetail(_ event: DayEvent, style: (symbol: String, color: Color)) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(event.title)
            } icon: {
                Image(systemName: style.symbol).foregroundStyle(style.color)
            }
            .font(.headline)
            Text(Format.time(event.at)).monospacedDigit()
            if let item = event.itemID.flatMap({ items[$0] }) {
                ItemName(item: item)
            }
            switch event.kind {
            case let .limitReached(reached):
                Text("\(Format.minutes(reached.minutes)) used today").foregroundStyle(.secondary)
            case let .extraMinute(use):
                reason(use.reason, itemID: use.itemID)
            case let .asked(request):
                reason(request.reason, itemID: request.itemID)
                if let note = request.note { Text("\u{201C}\(note)\u{201D}").italic() }
            case let .answered(grant, request):
                if let request {
                    Text("Asked at \(Format.time(request.at)) for \(request.reason == .alwaysAllow ? "it always" : MoreTime.describe(minutes: request.minutes))")
                        .foregroundStyle(.secondary)
                }
                if let why = grant.selfApproval { Text("Why: \u{201C}\(why)\u{201D}").italic() }
            case let .changed(grant):
                Text("\(grant.isSelfApproved ? "Self-approved" : "Approved by \(grant.by)") at \(Format.time(grant.at)): \(MoreTime.describe(minutes: grant.givenMinutes))")
                    .foregroundStyle(.secondary)
            case let .ended(grant):
                Text("\(grant.isSelfApproved ? "Self-approved" : "Approved by \(grant.by)") at \(Format.time(grant.at))")
                    .foregroundStyle(.secondary)
            case let .alert(alert):
                Text(alert.body).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding()
        .frame(idealWidth: 260)
    }

    /// "Over the Games limit", "During Bedtime, for the whole phone".
    @ViewBuilder
    private func reason(_ reason: BlockReason, itemID: UUID?) -> some View {
        if let policy, reason != .alwaysAllow {
            Text(RequestRow.describe(reason, itemID: itemID, policy: policy).capitalizedFirst).foregroundStyle(.secondary)
        }
    }

    /// Stable per app, across days and launches.
    static func color(for item: UUID) -> Color {
        let palette: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .indigo, .brown, .red, .mint, .cyan, .yellow]
        let hash = withUnsafeBytes(of: item.uuid) { $0.reduce(UInt(0)) { $0 &* 31 &+ UInt($1) } }
        return palette[Int(hash % UInt(palette.count))]
    }
}

/// A band across the calendar with zigzag edges, like tape torn and rejoined. `edgesOnly` draws just the two edges.
private struct TornTape: Shape {
    var edgesOnly = false
    private let tooth: CGFloat = 8, depth: CGFloat = 3, margin: CGFloat = 3

    func path(in rect: CGRect) -> Path {
        let top = zigzag(y: rect.minY + margin, in: rect)
        let bottom = zigzag(y: rect.maxY - margin - depth, in: rect)
        var path = Path()
        if edgesOnly {
            path.addLines(top)
            path.addLines(bottom)
        } else {
            path.addLines(top + bottom.reversed())
            path.closeSubpath()
        }
        return path
    }

    private func zigzag(y: CGFloat, in rect: CGRect) -> [CGPoint] {
        stride(from: rect.minX, through: rect.maxX + tooth, by: tooth / 2).enumerated().map { index, x in
            CGPoint(x: min(x, rect.maxX), y: y + (index.isMultiple(of: 2) ? 0 : depth))
        }
    }
}
