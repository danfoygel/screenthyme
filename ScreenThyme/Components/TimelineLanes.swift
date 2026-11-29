import SwiftUI
import ThymeCore

/// The day timeline (PLAN.md §4.8): the in-use strip from total fires, then one lane per app or website used that
/// day, from Apple's samples. A block's opacity is the share of its stretch the app was in use. It spans the active
/// hours (`TimelineSpan`); pinching zooms in around the fingers, and the axis and every lane scroll sideways together.
struct TimelineLanes: View {
    let timeline: DayTimeline
    let items: [UUID: TrackedItem]
    let dayStart: Date
    var tint: Color = .accentColor

    @State private var selected: UsageBlock?
    /// 1 shows the whole span; pinching changes it.
    @State private var scale: Double = 1
    @State private var position = ScrollPosition(edge: .leading)
    @State private var geometry: ScrollGeometry?
    /// While pinching. Gesture state, so a pinch that's cancelled can't leave a stale anchor for the next one.
    @GestureState private var pinch: Pinch?

    private struct Pinch: Equatable {
        var magnification: Double
        /// The time under the fingers when the pinch began, and how far across the screen it was.
        var anchor: Date
        var screenX: CGFloat
    }

    /// Room at each end, so the first and last labels aren't cut off.
    private let inset: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Timeline").font(.headline)
                Spacer()
                if drawnScale > 1 {
                    Button("Zoom out", systemImage: "minus.magnifyingglass", action: zoomOut)
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                }
            }
            if timeline.inUse.isEmpty && timeline.blocks.isEmpty {
                Text("No use recorded.").foregroundStyle(.secondary)
            } else {
                lanesView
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

    private var lanesView: some View {
        let axis = axis(scale: drawnScale)
        return ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 10) {
                labels(axis)
                lane(title: Text("In use"), height: 8, axis: axis) {
                    ForEach(Array(timeline.inUse.enumerated()), id: \.offset) { _, minute in
                        bar(start: minute.start, end: minute.end, height: 8, axis: axis)
                            .fill(Color.gray.opacity(minute.inferred ? 0.4 : 1))
                    }
                }
                ForEach(lanes, id: \.self) { item in
                    lane(title: ItemName(item: items[item]), height: 14, axis: axis) {
                        ForEach(timeline.blocks.filter { $0.itemID == item }) { block in
                            bar(start: block.start, end: block.end, height: 14, axis: axis)
                                .fill(tint.opacity(0.25 + 0.75 * block.intensity))
                                .onTapGesture { selected = block }
                        }
                    }
                }
            }
            .frame(width: axis.contentWidth, alignment: .leading)
        }
        .scrollIndicators(drawnScale > 1 ? .automatic : .hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollPosition($position)
        // On the scroll view, not its content, so the pinch's location is on screen (on the content it moves with
        // the scrolling). Scrolling stops while pinching: a pan under the fingers would fight the anchor.
        .simultaneousGesture(magnify)
        .scrollDisabled(pinch != nil)
        .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, new in geometry = new }
        // Pinching keeps the time under the fingers in place; when it ends (or is cancelled), at the scale it leaves.
        .onChange(of: pinch) { old, new in
            guard let pinch = new ?? old else { return }
            position.scrollTo(x: self.axis(scale: drawnScale).anchoredOffset(anchor: pinch.anchor,
                                                                             screenX: pinch.screenX))
        }
    }

    /// Items used that day with blocks, most first (a website seen only inside an app has none).
    private var lanes: [UUID] {
        let drawn = Set(timeline.blocks.map(\.itemID))
        return timeline.items.filter { drawn.contains($0.key) }.sorted { $0.value.seconds > $1.value.seconds }.map(\.key)
    }

    private var span: DateInterval {
        TimelineSpan.activeHours(day: DateInterval(start: dayStart, duration: 86400),
                                 intervals: timeline.inUse.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
                                    + timeline.blocks.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) })
    }

    private var viewportWidth: Double { Double(geometry?.containerSize.width ?? 0) }

    private func axis(scale: Double) -> TimelineSpan {
        TimelineSpan(span: span, width: viewportWidth, inset: inset, scale: scale)
    }

    /// The scale as drawn: mid-pinch, the pinch's.
    private var drawnScale: Double {
        let committed = axis(scale: scale).scale
        return pinch.map { axis(scale: committed * $0.magnification).scale } ?? committed
    }

    /// How far the content is scrolled, within its bounds (not the bounce past them).
    private var offset: CGFloat {
        CGFloat(axis(scale: drawnScale).clamp(offset: Double(geometry?.contentOffset.x ?? 0)))
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, pinch, _ in
                let screenX = pinch?.screenX ?? value.startLocation.x
                let anchor = pinch?.anchor ?? axis(scale: scale).date(atX: Double(offset + screenX))
                pinch = Pinch(magnification: value.magnification, anchor: anchor, screenX: screenX)
            }
            .onEnded { value in
                scale = axis(scale: axis(scale: scale).scale * value.magnification).scale
            }
    }

    private func zoomOut() {
        withAnimation {
            scale = 1
            position.scrollTo(x: 0)
        }
    }

    /// The lane's title stays at the screen's leading edge while the bars scroll under it.
    private func lane<Title: View, Bars: View>(title: Title, height: CGFloat, axis: TimelineSpan,
                                               @ViewBuilder bars: () -> Bars) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title
                .font(.caption)
                .lineLimit(1)
                .frame(width: max(0, viewportWidth - 2 * inset), alignment: .leading)
                .offset(x: inset + offset)
            ZStack(alignment: .topLeading) {
                Capsule().fill(.quaternary)
                    .frame(width: axis.trackWidth, height: height)
                    .offset(x: inset)
                bars()
            }
            .frame(width: axis.contentWidth, height: height, alignment: .topLeading)
        }
    }

    /// Hours, or quarter and half hours when zoomed in, as far apart as there's room for.
    private func labels(_ axis: TimelineSpan) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(axis.labels(dayStart: dayStart), id: \.self) { date in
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
        .frame(width: axis.contentWidth, height: 12, alignment: .topLeading)
    }

    private func bar(start: Date, end: Date, height: CGFloat, axis: TimelineSpan) -> some Shape {
        let left = axis.x(start)
        let right = max(left + 1.5, axis.x(end))
        return Rectangle().path(in: CGRect(x: left, y: 0, width: right - left, height: height))
    }

    private func detail(_ block: UsageBlock) -> some View {
        HStack {
            ItemName(item: items[block.itemID], showIcon: false)
            Spacer()
            Text("\(Format.time(block.start))–\(Format.time(block.end)) · \(Format.minutes(Int((block.seconds / 60).rounded())))")
                .monospacedDigit()
        }
        .font(.footnote)
        .padding(8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        .onTapGesture { selected = nil }
    }
}
