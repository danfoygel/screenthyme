import SwiftUI
import ThymeCore

/// The day timeline (PLAN.md §4.8): the in-use strip from total fires, then one lane per app or website used that
/// day, from Apple's samples. A block's opacity is the share of its stretch the app was in use. Like the Day timeline
/// (`UsageCalendar`), it joins an app's blocks across short pauses and leaves out use under 2 min, by the same setting.
struct TimelineLanes: View {
    let timeline: DayTimeline
    let items: [UUID: TrackedItem]
    let dayStart: Date
    var tint: Color = .accentColor

    /// The Day timeline's "Hide short use" option.
    @AppStorage("timelineHideShort") private var hideShort = true
    @State private var wholeDay = false
    @State private var selected: UsageBlock?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Timeline").font(.headline)
                Spacer()
                Picker("Span", selection: $wholeDay) {
                    Text("Active hours").tag(false)
                    Text("Whole day").tag(true)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            if timeline.inUse.isEmpty && shown.isEmpty {
                Text("No use recorded.").foregroundStyle(.secondary)
            } else {
                axis
                lane(title: inUseTitle) { width in
                    ForEach(Array(timeline.inUse.enumerated()), id: \.offset) { _, minute in
                        // An inferred minute (spread out from a burst of fires) is fainter than any app block.
                        bar(start: minute.start, end: minute.end, width: width)
                            .fill(tint.opacity(minute.inferred ? 0.15 : 1))
                    }
                }
                ForEach(lanes, id: \.self) { item in
                    lane(title: ItemName(item: items[item])) { width in
                        ForEach(shown.filter { $0.itemID == item }) { block in
                            bar(start: block.start, end: block.end, width: width)
                                .fill(tint.opacity(0.25 + 0.75 * block.intensity))
                                .onTapGesture { selected = block }
                        }
                    }
                }
                if lanes.isEmpty && !timeline.blocks.isEmpty {
                    Text("Only short use (under 2 min).").font(.footnote).foregroundStyle(.secondary)
                }
                if let selected {
                    detail(selected)
                }
            }
        }
    }

    /// The app blocks drawn: joined across short pauses, and without short use unless that's shown.
    private var shown: [UsageBlock] {
        CalendarLayout.visible(timeline.blocks, minimum: hideShort ? CalendarLayout.shortUse : 0)
    }

    /// Items with blocks drawn, most used first (a website seen only inside an app has none).
    private var lanes: [UUID] {
        let drawn = Set(shown.map(\.itemID))
        return timeline.items.filter { drawn.contains($0.key) }.sorted { $0.value.seconds > $1.value.seconds }.map(\.key)
    }

    private var span: DateInterval {
        let day = DateInterval(start: dayStart, duration: 86400)
        let starts = timeline.inUse.map(\.start) + shown.map(\.start)
        let ends = timeline.inUse.map(\.end) + shown.map(\.end)
        guard !wholeDay, let first = starts.min(), let last = ends.max() else { return day }
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .hour, for: first)?.start ?? first
        let end = calendar.dateInterval(of: .hour, for: last)?.end ?? last
        return DateInterval(start: max(day.start, start), end: min(day.end, max(end, start.addingTimeInterval(3600))))
    }

    /// Every lane's height, the in-use strip's too.
    private let laneHeight: CGFloat = 14

    /// The in-use strip's title, shaped like an app's (`ItemName`: a 22 pt icon, then the name) so the names line up.
    private var inUseTitle: some View {
        Label {
            Text("In use")
        } icon: {
            Image(systemName: "iphone")
                .font(.system(size: 15))
                .foregroundStyle(Color(white: 0.35))
                .frame(width: 22, height: 22)
                .background(LinearGradient(colors: [Color(white: 0.9), Color(white: 0.7)], startPoint: .top, endPoint: .bottom),
                            in: .rect(cornerRadius: 5))
        }
    }

    private func lane<Title: View, Bars: View>(title: Title,
                                               @ViewBuilder bars: @escaping (CGFloat) -> Bars) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title.font(.caption)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary).frame(height: laneHeight)
                    bars(geometry.size.width)
                }
            }
            .frame(height: laneHeight)
        }
    }

    private var axis: some View {
        GeometryReader { geometry in
            let hours = Int(span.duration / 3600)
            let step = max(1, hours / 6)
            ForEach(Array(stride(from: 0, through: hours, by: step)), id: \.self) { hour in
                let date = span.start.addingTimeInterval(Double(hour) * 3600)
                Text(date.formatted(.dateTime.hour()))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .position(x: x(date, width: geometry.size.width), y: 6)
            }
        }
        .frame(height: 12)
    }

    private func bar(start: Date, end: Date, width: CGFloat) -> some Shape {
        let left = x(start, width: width)
        let right = max(left + 1.5, x(end, width: width))
        return Rectangle().path(in: CGRect(x: left, y: 0, width: right - left, height: laneHeight))
    }

    private func x(_ date: Date, width: CGFloat) -> CGFloat {
        let fraction = date.timeIntervalSince(span.start) / span.duration
        return CGFloat(min(max(fraction, 0), 1)) * width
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
