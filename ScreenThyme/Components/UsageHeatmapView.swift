import SwiftUI
import ThymeCore

/// When in the week use happens (`UsageHeatmap`), GitHub's way: weekdays down, hours across, stronger colour for more
/// use on average (fixed bands of minutes, `UsageHeatmap.level`). Hollow squares are hours no reported day covers yet.
/// Tap a square for its numbers, or the Less–More legend for every shade's band (`UsageHeatmap.bands`).
/// With places (a parent's view of a kid who shares location), each square takes the colour of the place with the most
/// use in that hour, from a fixed palette for the top places and grey for the rest (or where the phone was isn't
/// known), with a legend naming them and a line saying what the colours mean.
/// A picker above chooses the span (`UsageHeatmap.Range`), the same on every screen and kept on the phone.
/// It draws pickups and notifications too (`PickupHeatmap`), given how to say a square's average and what none is.
struct UsageHeatmapView: View {
    var tint: Color = .accentColor
    /// An hour's average above 0: "15 min" (use), "3.5 pickups".
    var amount: (Double) -> String = Self.useAmount
    /// "No use", "No pickups": nothing in the span, or in a square.
    var none = "No use"
    /// Names a place; given with a heat map that has places.
    var placeName: ((Whereabouts) -> String)?
    /// Changes when the data does, so the heat map is built again; redraws don't rebuild it.
    var refresh: Int = 0
    let build: (UsageHeatmap.Range) -> UsageHeatmap
    @AppStorage("heatmapRange") private var range: UsageHeatmap.Range = .month
    @State private var heatmap = UsageHeatmap(cells: [], reportedDays: 0)
    @State private var selected: UsageHeatmap.Cell?
    @State private var showsBands = false
    /// The grid's width, measured: squares sized to fit it.
    @State private var width: CGFloat = 0

    private let spacing: CGFloat = 2
    private let gutter: CGFloat = 30

    private var side: CGFloat { max(4, (width - gutter - spacing * 24) / 24) }

    var body: some View {
        let calendar = Calendar.current
        let weekdays = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        VStack(alignment: .leading, spacing: 8) {
            Picker("Period", selection: $range) {
                ForEach(UsageHeatmap.Range.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            VStack(alignment: .leading, spacing: spacing) {
                ForEach(weekdays, id: \.self) { weekday in
                    HStack(spacing: spacing) {
                        Text(calendar.shortStandaloneWeekdaySymbols[weekday - 1])
                            .frame(width: gutter, height: side, alignment: .leading)
                        ForEach(0..<24, id: \.self) { hour in
                            square(cell(weekday: weekday, hour: hour))
                        }
                    }
                }
                HStack(spacing: spacing) {
                    Color.clear.frame(width: gutter, height: 1)
                    ForEach(0..<24, id: \.self) { hour in
                        Color.clear.frame(width: side, height: 12)
                            .overlay(alignment: .leading) {
                                if hour % 6 == 0 { Text(Self.hourStart(hour), format: .dateTime.hour()).fixedSize() }
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary)
            HStack(alignment: .firstTextBaseline) {
                Text(selected.map(describe) ?? summary)
                    .font(.caption)
                    .foregroundStyle(selected == nil ? .secondary : .primary)
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                legend
            }
            if hasPlaces {
                placesLegend
                Text(Self.placesFooter).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .task(id: "\(range.rawValue).\(refresh)") { heatmap = build(range) }
        .onChange(of: range) { selected = nil }
    }

    /// Before the first build there are no cells: hollow squares.
    private func cell(weekday: Int, hour: Int) -> UsageHeatmap.Cell {
        heatmap.cells.isEmpty ? .init(weekday: weekday, hour: hour, value: nil, days: 0) : heatmap.cell(weekday: weekday, hour: hour)
    }

    private func square(_ cell: UsageHeatmap.Cell) -> some View {
        let shape = RoundedRectangle(cornerRadius: 2)
        return shape
            .fill(fill(cell))
            .overlay { if cell.value == nil { shape.strokeBorder(.secondary.opacity(0.3), lineWidth: 0.5) } }
            .overlay { if selected == cell { shape.strokeBorder(.primary, lineWidth: 1.5) } }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .onTapGesture { selected = selected == cell ? nil : cell }
    }

    private func fill(_ cell: UsageHeatmap.Cell) -> Color {
        guard cell.value != nil else { return .clear }
        return Self.fill(level: heatmap.level(cell), tint: hasPlaces ? placeColor(cell.whereabouts) : tint)
    }

    private var hasPlaces: Bool { placeName != nil && !heatmap.places.isEmpty }

    /// A top place's colour (`PlaceColors`, shared with the timeline); grey for any other.
    private func placeColor(_ whereabouts: Whereabouts?) -> Color {
        guard let whereabouts else { return PlaceColors.other }
        return PlaceColors.color(whereabouts, in: heatmap.places)
    }

    private var placesLegend: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(heatmap.places, id: \.self) { whereabouts in
                legendItem(placeName?(whereabouts) ?? "", color: placeColor(whereabouts))
            }
            if let greyName { legendItem(greyName, color: PlaceColors.other) }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    /// What the grey squares are: other places, hours where the location isn't known, or both; nil when none are.
    private var greyName: String? {
        let grey = heatmap.cells.joined().filter { $0.whereabouts == nil && ($0.value ?? 0) > 0 }
        let other = grey.contains(where: \.isPlaced), unknown = grey.contains { !$0.isPlaced }
        return other && unknown ? "\(PlaceColors.otherName) or not known" : other ? PlaceColors.otherName
            : unknown ? Self.notKnownName : nil
    }

    private static let notKnownName = "Location not known"

    private func legendItem(_ name: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name).lineLimit(1)
        }
    }

    static func fill(level: Int, tint: Color) -> Color {
        level == 0 ? Color.secondary.opacity(0.15) : tint.opacity([0.3, 0.5, 0.75, 1][level - 1])
    }

    private var legendTint: Color { hasPlaces ? .gray : tint }

    /// Less to More; a tap shows what each shade means.
    private var legend: some View {
        Button { showsBands = true } label: {
            HStack(spacing: spacing) {
                Text("Less").padding(.trailing, 2)
                ForEach(0..<5, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2).fill(Self.fill(level: level, tint: legendTint))
                        .frame(width: 10, height: 10)
                }
                Text("More").padding(.leading, 2)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Shades")
        .accessibilityHint("Shows what each shade means")
        .popover(isPresented: $showsBands) {
            bandsList
                .padding()
                .presentationCompactAdaptation(.popover)
        }
    }

    /// Each shade with its band of an hour's average, from the heat map's own thresholds.
    private var bandsList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Average in the hour").font(.caption.bold())
            ForEach(heatmap.bands, id: \.level) { band in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(Self.fill(level: band.level, tint: legendTint))
                        .frame(width: 12, height: 12)
                    Text(bandName(band)).font(.caption)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize()
    }

    /// "No use", "Under 5 min", "5 min to 15 min", "30 min or more".
    private func bandName(_ band: UsageHeatmap.Band) -> String {
        if band.level == 0 { return none }
        guard band.from > 0 else { return band.to.map { "Under \(amount($0))" } ?? "Any" }
        guard let to = band.to else { return "\(amount(band.from)) or more" }
        return "\(amount(band.from)) to \(amount(to))"
    }

    // MARK: - Text

    static let footer = "Average use in each hour of the week over the chosen period, on the days the phone reported use. Tap a square for its numbers, or the legend for what each shade means."

    static let placesFooter = "Each square's colour is where most of that hour's use was; grey when that's another place or isn't known."

    private var summary: String {
        guard let busiest = heatmap.busiest else { return "\(none) \(range.period)." }
        return "Busiest: \(describe(busiest))"
    }

    /// "Saturday 8 PM–9 PM: 15 min on average, over 4 days".
    private func describe(_ cell: UsageHeatmap.Cell) -> String {
        let day = Calendar.current.standaloneWeekdaySymbols[cell.weekday - 1]
        let hours = "\(Self.hourStart(cell.hour).formatted(.dateTime.hour()))–\(Self.hourStart(cell.hour + 1).formatted(.dateTime.hour()))"
        guard let value = cell.value else { return "\(day) \(hours): not reported yet" }
        let use = value == 0 ? none.lowercased() : amount(value)
        let place = !hasPlaces || value == 0 ? "" : !cell.isPlaced ? ", location not known"
            : ", mostly at \(cell.whereabouts.map { placeName?($0) ?? "" } ?? "other places")"
        return "\(day) \(hours): \(use) on average, over \(cell.days) \(cell.days == 1 ? "day" : "days")\(place)"
    }

    nonisolated static func useAmount(_ seconds: Double) -> String {
        seconds < 30 ? "under 1 min" : Format.minutes(Int((seconds / 60).rounded()))
    }

    /// "3.5 pickups", "1 notification": counts averaged to one decimal.
    nonisolated static func countAmount(_ one: String, _ many: String) -> (Double) -> String {
        { value in
            let rounded = (value * 10).rounded() / 10
            if rounded == 0 { return "under 0.1 \(many)" }
            return "\(rounded.formatted(.number.precision(.fractionLength(0...1)))) \(rounded == 1 ? one : many)"
        }
    }

    /// `hour` o'clock on a day without a clock change, for its label (24 is the next midnight).
    private static func hourStart(_ hour: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 15, hour: hour))!
    }
}
