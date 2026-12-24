import SwiftUI
import ThymeCore

/// The day timeline (PLAN.md §4.8): one lane per app or website used that day, from Apple's samples, under the in-use
/// strip, which is their sum (`InUseStrip`). A block's opacity is the share of its stretch the app was in use. Like the
/// Day timeline (`UsageCalendar`), it joins an app's blocks across short pauses and leaves out use under 2 min, by the
/// same setting.
/// It spans the active hours (`TimelineSpan`); pinching zooms in around the fingers, and the axis and every lane scroll
/// sideways together. A dotted line runs down every lane under each label.
/// With where the phone was (a parent's view of a kid who shares location), the strip and blocks take the colour of
/// the place they were used at (`PlaceColors`, the day's top places), changing colour where the phone moved, with a
/// legend naming them (outside the scrolling lanes).
struct TimelineLanes: View {
    @Environment(AppModel.self) private var model
    let timeline: DayTimeline
    let items: [UUID: TrackedItem]
    let dayStart: Date
    var tint: Color = .accentColor
    var location: LocationDay?
    /// Names a place; given with `location`.
    var placeName: (Whereabouts) -> String = { _ in "" }

    /// The Day timeline's "Hide short use" option.
    @AppStorage("timelineHideShort") private var hideShort = true
    @State private var selected: UsageBlock?
    /// 1 shows the whole span; pinching changes it.
    @State private var scale: Double = 1
    @State private var position = ScrollPosition(edge: .leading)
    @State private var viewportWidth: Double = 0
    /// How far the content is scrolled, read only when a pinch begins. Not state, so scrolling never re-runs `body`.
    @State private var scrolled = ScrollOffset()
    /// While pinching. Gesture state, so a pinch that's cancelled can't leave a stale anchor for the next one.
    @GestureState private var pinch: Pinch?

    @MainActor private final class ScrollOffset {
        var x: Double = 0
    }

    private struct Pinch: Equatable {
        var magnification: Double
        /// The time under the fingers when the pinch began, and how far across the screen it was.
        var anchor: Date
        var screenX: CGFloat
    }

    /// Room at each end, so the first and last labels aren't cut off.
    private let inset: CGFloat = 14

    var body: some View {
        // Once per body, not per bar or legend entry: a pinch re-runs body every frame.
        let listed = listedBlocks
        let shown = shown(listed)
        let span = span(shown)
        let axis = self.axis(scale: drawnScale(span: span), span: span)
        let top = topPlaces
        let legend = legendPlaces(shown, top: top)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Timeline").font(.headline)
                Spacer()
                if axis.scale > 1 {
                    Button("Zoom out", systemImage: "minus.magnifyingglass", action: zoomOut)
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                }
            }
            if listed.isEmpty {
                Text("No app use recorded.").foregroundStyle(.secondary)
            } else if shown.isEmpty {
                Text("Only short use (under 2 min).").foregroundStyle(.secondary)
            } else {
                lanesView(shown, axis: axis, span: span, top: top)
                if !legend.isEmpty {
                    placesLegend(legend)
                }
                if let selected {
                    detail(selected)
                }
            }
        }
        .onChange(of: dayStart) {
            scale = 1
            position.scrollTo(x: 0)
            selected = nil
        }
    }

    private func lanesView(_ shown: [UsageBlock], axis: TimelineSpan, span: DateInterval, top: [Whereabouts]) -> some View {
        let blocks = Dictionary(grouping: shown, by: \.itemID)
        // Once per body: the labels and the gridlines share them.
        let ticks = axis.labels(dayStart: dayStart)
        return ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: labelsGap) {
                labels(ticks, axis: axis)
                lane(title: inUseTitle, axis: axis) {
                    let strip = inUse(shown)
                    // Stretches that touch get no least width: zoomed out, they'd overlap and add up to darker.
                    let touching = Set(strip.map(\.start)).intersection(strip.map(\.end))
                    ForEach(strip, id: \.start) { stretch in
                        let opacity = Self.opacity(stretch.intensity)
                        let least = touching.contains(stretch.start) || touching.contains(stretch.end) ? 0 : Self.leastWidth
                        if let location {
                            ForEach(PlaceStays.segments(start: stretch.start, end: stretch.end, stays: location.stays),
                                    id: \.self) { segment in
                                bar(start: segment.start, end: segment.end, axis: axis, least: least)
                                    .fill(PlaceColors.color(segment.whereabouts, in: top).opacity(opacity))
                            }
                        } else {
                            bar(start: stretch.start, end: stretch.end, axis: axis, least: least)
                                .fill(tint.opacity(opacity))
                        }
                    }
                }
                ForEach(lanes(blocks), id: \.self) { item in
                    lane(title: ItemName(item: items[item], iconSlot: 22), axis: axis) {
                        ForEach(blocks[item] ?? []) { block in
                            let opacity = Self.opacity(block.intensity)
                            Group {
                                if let location {
                                    ForEach(PlaceStays.segments(start: block.start, end: block.end,
                                                                stays: location.stays), id: \.self) { segment in
                                        bar(start: segment.start, end: segment.end, axis: axis)
                                            .fill(PlaceColors.color(segment.whereabouts, in: top).opacity(opacity))
                                    }
                                } else {
                                    bar(start: block.start, end: block.end, axis: axis)
                                        .fill(tint.opacity(opacity))
                                }
                            }
                            .onTapGesture { selected = block }
                        }
                    }
                }
            }
            .frame(width: axis.contentWidth, alignment: .leading)
            // In the scrolling content, so the lines move and zoom with the bars.
            .background(alignment: .topLeading) { gridlines(ticks, axis: axis) }
        }
        .scrollIndicators(axis.scale > 1 ? .automatic : .hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollPosition($position)
        // On the scroll view, not its content, so the pinch's location is on screen (on the content it moves with
        // the scrolling). Scrolling stops while pinching: a pan under the fingers would fight the anchor.
        .simultaneousGesture(magnify(span: span))
        .scrollDisabled(pinch != nil)
        .onScrollGeometryChange(for: Double.self, of: { Double($0.containerSize.width) }) { _, new in viewportWidth = new }
        .onScrollGeometryChange(for: Double.self, of: { Double($0.contentOffset.x) }) { _, new in scrolled.x = new }
        // Pinching keeps the time under the fingers in place; when it ends (or is cancelled), at the scale it leaves.
        .onChange(of: pinch) { old, new in
            guard let pinch = new ?? old else { return }
            position.scrollTo(x: self.axis(scale: drawnScale(span: span), span: span)
                .anchoredOffset(anchor: pinch.anchor, screenX: pinch.screenX))
        }
    }

    /// The day's places with the most use: they get colours.
    private var topPlaces: [Whereabouts] { location?.topPlaces() ?? [] }

    private func placeColor(_ whereabouts: Whereabouts) -> Color {
        PlaceColors.color(whereabouts, in: topPlaces)
    }

    /// The top places, and grey for the rest when the timeline draws any of it.
    private func legendPlaces(_ shown: [UsageBlock], top: [Whereabouts]) -> [(name: String, color: Color)] {
        guard let location else { return [] }
        let others = shown.contains { block in
            PlaceStays.segments(start: block.start, end: block.end, stays: location.stays).contains { !top.contains($0.whereabouts) }
        }
        return top.map { (placeName($0), PlaceColors.color($0, in: top)) } + (others ? [(PlaceColors.otherName, PlaceColors.other)] : [])
    }

    private func placesLegend(_ places: [(name: String, color: Color)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(Array(places.enumerated()), id: \.offset) { _, place in
                HStack(spacing: 4) {
                    Circle().fill(place.color).frame(width: 8, height: 8)
                    Text(place.name).lineLimit(1)
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    /// The day's blocks without those of apps in the Hidden category (`FamilyCategoryMoves.isHidden`), which get no lane.
    private var listedBlocks: [UsageBlock] {
        let hidden = model.isParent ? model.data.categoryMoves : AppGroup.categoryMoves(items: items)
        let hiddenItems = Set(timeline.blocks.map(\.itemID)).filter { items[$0].map { hidden.isHidden($0, in: items) } ?? false }
        return timeline.blocks.filter { !hiddenItems.contains($0.itemID) }
    }

    /// The app blocks drawn: joined across short pauses, and without short use unless that's shown.
    private func shown(_ listed: [UsageBlock]) -> [UsageBlock] {
        CalendarLayout.visible(listed, minimum: hideShort ? CalendarLayout.shortUse : 0)
    }

    /// The Phone in use row: the blocks drawn below it, added up.
    private func inUse(_ shown: [UsageBlock]) -> [InUseStretch] {
        InUseStrip.stretches(shown, websites: Set(shown.map(\.itemID).filter { items[$0]?.kind == .domain }))
    }

    /// A bar's opacity, for the share of it the app (or the phone) was in use.
    private static func opacity(_ intensity: Double) -> Double { 0.25 + 0.75 * intensity }

    /// Items with blocks drawn, most used first (a website seen only inside an app has none).
    private func lanes(_ blocks: [UUID: [UsageBlock]]) -> [UUID] {
        timeline.items.filter { blocks[$0.key] != nil }.sorted { $0.value.seconds > $1.value.seconds }.map(\.key)
    }

    private func span(_ shown: [UsageBlock]) -> DateInterval {
        TimelineSpan.activeHours(day: DateInterval(start: dayStart, duration: 86400),
                                 intervals: shown.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) })
    }

    /// `span` walks every block, so callers compute it once and pass it in.
    private func axis(scale: Double, span: DateInterval) -> TimelineSpan {
        TimelineSpan(span: span, width: viewportWidth, inset: inset, scale: scale)
    }

    /// The scale as drawn: mid-pinch, the pinch's.
    private func drawnScale(span: DateInterval) -> Double {
        let committed = axis(scale: scale, span: span).scale
        return pinch.map { axis(scale: committed * $0.magnification, span: span).scale } ?? committed
    }

    private func magnify(span: DateInterval) -> some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, pinch, _ in
                let screenX = pinch?.screenX ?? value.startLocation.x
                // At the pinch's start only: where the content is scrolled, within its bounds (not the bounce past them).
                let anchor = pinch?.anchor ?? {
                    let axis = self.axis(scale: scale, span: span)
                    return axis.date(atX: axis.clamp(offset: scrolled.x) + Double(screenX))
                }()
                pinch = Pinch(magnification: value.magnification, anchor: anchor, screenX: screenX)
            }
            .onEnded { value in
                scale = axis(scale: axis(scale: scale, span: span).scale * value.magnification, span: span).scale
            }
    }

    private func zoomOut() {
        withAnimation {
            scale = 1
            position.scrollTo(x: 0)
        }
    }

    /// Every lane's height, the in-use strip's too.
    private let laneHeight: CGFloat = 14

    /// The in-use strip's title: plain text at the bar's leading edge (no icon, unlike an app's row).
    private var inUseTitle: some View {
        Text("Phone in use")
    }

    /// The lane's title stays at the screen's leading edge while the bars scroll under it (a visual effect, so
    /// scrolling doesn't re-run `body`).
    private func lane<Title: View, Bars: View>(title: Title, axis: TimelineSpan,
                                               @ViewBuilder bars: () -> Bars) -> some View {
        // The title gets a slot taller than a 22 pt app icon, which overflows a caption line, so no icon sits on its bar.
        VStack(alignment: .leading, spacing: 4) {
            title
                .font(.caption)
                .lineLimit(1)
                .frame(minHeight: 24, alignment: .leading)
                .frame(width: max(0, viewportWidth - 2 * inset), alignment: .leading)
                .visualEffect { [inset] content, proxy in
                    content.offset(x: inset - proxy.frame(in: .scrollView).minX)
                }
            ZStack(alignment: .topLeading) {
                Capsule().fill(.quaternary)
                    .frame(width: axis.trackWidth, height: laneHeight)
                    .offset(x: inset)
                bars()
            }
            .frame(width: axis.contentWidth, height: laneHeight, alignment: .topLeading)
        }
    }

    /// The labels' row: its height, and the space under it.
    private let labelsHeight: CGFloat = 12
    private let labelsGap: CGFloat = 10

    /// Hours, or quarter and half hours when zoomed in, as far apart as there's room for.
    private func labels(_ ticks: [Date], axis: TimelineSpan) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(ticks, id: \.self) { date in
                Group {
                    if Calendar.current.component(.minute, from: date) == 0 {
                        Text(date.formatted(.dateTime.hour()))
                    } else {
                        Text(UsageCalendar.minuteFormat.string(from: date))
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .position(x: axis.x(date), y: 6)
            }
        }
        .frame(width: axis.contentWidth, height: labelsHeight, alignment: .topLeading)
    }

    /// A dotted line down every lane under each label, behind the bars, on the bars' own scale.
    private func gridlines(_ ticks: [Date], axis: TimelineSpan) -> some View {
        GeometryReader { geometry in
            Path { path in
                for date in ticks {
                    let x = axis.x(date)
                    path.move(to: CGPoint(x: x, y: labelsHeight + labelsGap))
                    path.addLine(to: CGPoint(x: x, y: geometry.size.height))
                }
            }
            .stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
        }
        .allowsHitTesting(false)
    }

    /// A bar's least width, so the shortest use still shows.
    private static let leastWidth: Double = 1.5

    private func bar(start: Date, end: Date, axis: TimelineSpan, least: Double = leastWidth) -> some Shape {
        let left = axis.x(start)
        let right = max(left + least, axis.x(end))
        return Rectangle().path(in: CGRect(x: left, y: 0, width: right - left, height: laneHeight))
    }

    private func detail(_ block: UsageBlock) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                ItemName(item: items[block.itemID], showIcon: false)
                Spacer()
                Text("\(Format.time(block.start))–\(Format.time(block.end)) · \(Format.minutes(Int((block.seconds / 60).rounded())))")
                    .monospacedDigit()
            }
            if let location {
                let segments = PlaceStays.segments(start: block.start, end: block.end, stays: location.stays)
                if segments.count == 1, let only = segments.first {
                    Text("At \(placeName(only.whereabouts))").foregroundStyle(.secondary)
                } else {
                    ForEach(segments, id: \.self) { segment in
                        HStack(spacing: 4) {
                            Circle().fill(placeColor(segment.whereabouts)).frame(width: 8, height: 8)
                            Text(placeName(segment.whereabouts))
                            Spacer()
                            Text("\(Format.time(segment.start))–\(Format.time(segment.end))").monospacedDigit()
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.footnote)
        .padding(8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        .onTapGesture { selected = nil }
    }
}
