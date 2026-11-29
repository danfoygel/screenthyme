import SwiftUI
import ThymeCore

/// The day timeline (PLAN.md §4.8): the in-use strip from total fires, then one lane per app or website used that
/// day, from Apple's samples. A block's opacity is the share of its stretch the app was in use. Like the Day timeline
/// (`UsageCalendar`), it joins an app's blocks across short pauses and leaves out use under 2 min, by the same setting.
/// With where the phone was (a parent's view of a kid who shares location), the strip and blocks take the colour of
/// the place they were used at (`PlaceColors`, the day's top places), changing colour where the phone moved, with a
/// legend naming them.
struct TimelineLanes: View {
    let timeline: DayTimeline
    let items: [UUID: TrackedItem]
    let dayStart: Date
    var tint: Color = .accentColor
    var location: LocationDay?
    /// Names a place; given with `location`.
    var placeName: (Whereabouts) -> String = { _ in "" }

    /// The Day timeline's "Hide short use" option.
    @AppStorage("timelineHideShort") private var hideShort = true
    @State private var wholeDay = false
    @State private var selected: UsageBlock?
    @State private var labelWidth: CGFloat = 36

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
                VStack(alignment: .leading, spacing: 10) {
                    lane(title: inUseTitle) { width in
                        ForEach(Array(timeline.inUse.enumerated()), id: \.offset) { _, minute in
                            // An inferred minute (spread out from a burst of fires) is fainter than any app block.
                            let opacity = minute.inferred ? 0.15 : 1
                            if let location {
                                ForEach(PlaceStays.segments(start: minute.start, end: minute.end, stays: location.stays),
                                        id: \.self) { segment in
                                    bar(start: segment.start, end: segment.end, width: width)
                                        .fill(placeColor(segment.whereabouts).opacity(opacity))
                                }
                            } else {
                                bar(start: minute.start, end: minute.end, width: width)
                                    .fill(tint.opacity(opacity))
                            }
                        }
                    }
                    ForEach(lanes, id: \.self) { item in
                        lane(title: ItemName(item: items[item])) { width in
                            ForEach(shown.filter { $0.itemID == item }) { block in
                                let opacity = 0.25 + 0.75 * block.intensity
                                Group {
                                    if let location {
                                        ForEach(PlaceStays.segments(start: block.start, end: block.end, stays: location.stays),
                                                id: \.self) { segment in
                                            bar(start: segment.start, end: segment.end, width: width)
                                                .fill(placeColor(segment.whereabouts).opacity(opacity))
                                        }
                                    } else {
                                        bar(start: block.start, end: block.end, width: width)
                                            .fill(tint.opacity(opacity))
                                    }
                                }
                                .onTapGesture { selected = block }
                            }
                        }
                    }
                }
                .background { gridlines }
                if lanes.isEmpty && !timeline.blocks.isEmpty {
                    Text("Only short use (under 2 min).").font(.footnote).foregroundStyle(.secondary)
                }
                if location != nil, !legendPlaces.isEmpty {
                    placesLegend
                }
                if let selected {
                    detail(selected)
                }
            }
        }
    }

    /// The day's places with the most use: they get colours.
    private var topPlaces: [Whereabouts] { location?.topPlaces() ?? [] }

    private func placeColor(_ whereabouts: Whereabouts) -> Color {
        PlaceColors.color(whereabouts, in: topPlaces)
    }

    /// The top places, and grey for the rest when the timeline draws any of it.
    private var legendPlaces: [(name: String, color: Color)] {
        guard let location else { return [] }
        let top = topPlaces
        let stretches = timeline.inUse.map { ($0.start, $0.end) } + shown.map { ($0.start, $0.end) }
        let others = stretches.contains { start, end in
            PlaceStays.segments(start: start, end: end, stays: location.stays).contains { !top.contains($0.whereabouts) }
        }
        return top.map { (placeName($0), placeColor($0)) } + (others ? [(PlaceColors.otherName, PlaceColors.other)] : [])
    }

    private var placesLegend: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(Array(legendPlaces.enumerated()), id: \.offset) { _, place in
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
        // The title gets a slot taller than a 22 pt app icon, which overflows a caption line, so no icon sits on its bar.
        VStack(alignment: .leading, spacing: 4) {
            title.font(.caption).frame(minHeight: 24, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary).frame(height: laneHeight)
                    bars(geometry.size.width)
                }
            }
            .frame(height: laneHeight)
        }
    }

    /// The span's whole hours and the clock hour it starts at.
    private var hours: (count: Int, startHour: Int) {
        (Int(span.duration / 3600), Calendar.current.component(.hour, from: span.start))
    }

    private func ticks(width: CGFloat) -> [TimelineAxis.Tick] {
        TimelineAxis.ticks(startHour: hours.startHour, hours: hours.count, width: width,
                           labelWidth: labelWidth, minGap: 8)
    }

    private var axis: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ForEach(ticks(width: width).filter(\.labeled), id: \.offset) { tick in
                Text(span.start.addingTimeInterval(Double(tick.offset) * 3600).formatted(.dateTime.hour()))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .position(x: TimelineAxis.labelX(offset: tick.offset, hours: hours.count, width: width,
                                                     labelWidth: labelWidth), y: 6)
            }
        }
        .frame(height: 12)
        .background(alignment: .leading) {
            // The widest label the axis can show (10 PM, 12 PM…), measured in this locale and text size.
            ZStack(alignment: .leading) {
                ForEach(sampleHours, id: \.self) { hour in
                    Text(hour.formatted(.dateTime.hour())).font(.caption2).fixedSize()
                }
            }
            .hidden()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { labelWidth = max($0, 1) }
        }
    }

    /// Two-digit hours on this day in the local calendar, to measure the widest label.
    private var sampleHours: [Date] {
        [22, 12, 10].compactMap { Calendar.current.date(bySettingHour: $0, minute: 0, second: 0, of: dayStart) }
    }

    /// A dotted line down every lane at each tick's hour, behind the bars, on the bars' own scale.
    private var gridlines: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            Path { path in
                for tick in ticks(width: width) {
                    let x = TimelineAxis.x(offset: tick.offset, hours: hours.count, width: width)
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: geometry.size.height))
                }
            }
            .stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
        }
        .allowsHitTesting(false)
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
