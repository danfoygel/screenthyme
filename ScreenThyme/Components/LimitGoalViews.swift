import BugFilerUI
import Charts
import SwiftUI
import ThymeCore

/// Adaptive goals (PLAN.md "Adaptive goals"), on parents' phones and the kid's: a limit's goal in one line, its
/// settings, its history and the chart of it. `days` are the days judged (`LimitGoalDay`).

/// "Limit 1 h 0 min · Goal 30 min · Now 45 min", for today; nothing for a limit without a goal.
struct LimitGoalSummary: View {
    let limit: AppLimit
    let days: [LimitGoalDay]

    var body: some View {
        if limit.enabled, let text = Self.text(limit, days: days) { Text(text) }
    }

    static func text(_ limit: AppLimit, days: [LimitGoalDay]) -> String? {
        guard let goal = limit.goal else { return nil }
        let (set, now) = today(limit, days: days)
        return "Limit \(Format.minutes(set)) · Goal \(Format.minutes(goal.minutes)) · Now \(Format.minutes(now))"
    }

    /// Today's limit as parents set it, and adapted, before extra time.
    static func today(_ limit: AppLimit, days: [LimitGoalDay]) -> (set: Int, now: Int) {
        let set = limit.minutes(on: Calendar.current.component(.weekday, from: Date()))
        return (set, limit.adapted(set, reduction: days.reduction(for: limit, on: DayKey(Date()))))
    }
}

/// A limit's row that opens its goal's history; just the row for a limit without one.
struct LimitGoalLink<Row: View>: View {
    let limit: AppLimit
    let days: [LimitGoalDay]
    @ViewBuilder let row: () -> Row

    var body: some View {
        if limit.goal != nil {
            NavigationLink { LimitGoalView(limit: limit, days: days.history(of: limit.id)) } label: { row() }
        } else {
            row()
        }
    }
}

/// One limit's goal, to look at: today's numbers and every day judged.
struct LimitGoalView: View {
    let limit: AppLimit
    /// Newest first.
    let days: [LimitGoalDay]

    var body: some View {
        List {
            if let goal = limit.goal {
                let (set, now) = LimitGoalSummary.today(limit, days: days)
                Section { WalkthroughRows("goal.today") {
                    LabeledContent("Limit", value: Format.minutes(set))
                    LabeledContent("Goal", value: Format.minutes(goal.minutes))
                    LabeledContent("Now", value: Format.minutes(now)).bold()
                } } header: {
                    Text("Today").walkthroughScrollAnchor("goal.today")
                } footer: {
                    Text("A day over the goal takes \(Format.minutes(goal.failDecrement)) off the limit, down to the goal. A day within it puts \(Format.minutes(goal.successIncrement)) back, up to the limit.")
                }
            }
            LimitGoalHistorySection(days: days)
        }
        .navigationTitle(limit.name)
        .navigationBarTitleDisplayMode(.inline)
        .walkthrough(Walkthroughs.limitGoal, help: .limitGoal)
        .bugButton()
    }
}

/// The goal's settings in a parent's limit editor.
struct LimitGoalSection: View {
    @Binding var limit: AppLimit
    let days: [LimitGoalDay]

    var body: some View {
        Section { WalkthroughRows("limit.goal") {
            Toggle("Goal", isOn: Binding(get: { limit.goal != nil },
                                         set: { limit.goal = $0 ? .suggested(for: limit) : nil }))
                .disabled(limit.goal == nil && limit.largestMinutes < 10)
            if let goal = limit.goal {
                MinutesStepper("\(Format.minutes(goal.minutes)) a day", minutes: binding(goal, \.minutes),
                               range: 5...max(5, limit.largestMinutes - 5))
                MinutesStepper(minutes: binding(goal, \.failDecrement), range: 5...120) {
                    LabeledContent("When missed", value: "−\(Format.minutes(goal.failDecrement))")
                }
                MinutesStepper(minutes: binding(goal, \.successIncrement), range: 5...120) {
                    LabeledContent("When met", value: "+\(Format.minutes(goal.successIncrement))")
                }
                LabeledContent("Limit now", value: Format.minutes(LimitGoalSummary.today(limit, days: days).now))
            }
        } } header: {
            Text("Adaptive goal").walkthroughScrollAnchor("limit.goal")
        } footer: {
            if limit.goal == nil {
                Text("With a goal, the limit goes down after a day over the goal and back up after a day within it.")
            } else {
                Text("The limit goes down after a day over the goal, never below the goal, and up after a day within it, never above the time you set. Turning the goal off and saving starts it over.")
            }
        }
        // Lowering the limit brings the goal down with it.
        .onChange(of: limit.largestMinutes) { limit.keepGoalBelowLimit() }
    }

    private func binding(_ goal: LimitGoal, _ keyPath: WritableKeyPath<LimitGoal, Int>) -> Binding<Int> {
        Binding(get: { limit.goal?[keyPath: keyPath] ?? goal[keyPath: keyPath] },
                set: { limit.goal?[keyPath: keyPath] = $0 })
    }
}

/// The chart and the days judged, newest first; with `preview`, that many, and a link to the rest.
struct LimitGoalHistorySection: View {
    let days: [LimitGoalDay]
    var preview: Int?

    var body: some View {
        Section {
            if days.isEmpty {
                Text("No day judged yet. The first is judged after midnight.").foregroundStyle(.secondary)
                    .walkthroughArea("goal.history")
            } else {
                LimitGoalChart(days: days).walkthroughArea("goal.history")
                ForEach(days.prefix(preview ?? days.count)) { LimitGoalDayRow(day: $0).walkthroughArea("goal.history") }
                if let preview, days.count > preview {
                    NavigationLink("All \(days.count) days") {
                        List { LimitGoalHistorySection(days: days) }
                            .navigationTitle("Goal history")
                            .walkthrough(Walkthroughs.goalHistory, help: .limitGoal)
                            .bugButton()
                    }
                }
            }
        } header: {
            Text("Goal history").walkthroughScrollAnchor("goal.history")
        } footer: {
            if !days.isEmpty {
                Text("\(days.filter(\.isMet).count) of \(days.count) days met. Days the phone had no data for aren't judged.")
            }
        }
    }
}

struct LimitGoalDayRow: View {
    let day: LimitGoalDay

    var body: some View {
        HStack {
            Image(systemName: day.isMet ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(day.isMet ? Color.green : Color.orange)
            VStack(alignment: .leading) {
                Text(day.day.start().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                Text("\(day.isMet ? "Met" : "Missed"): \(Format.minutes(day.usedMinutes)) of \(Format.minutes(day.goalMinutes))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text(day.nextMinutes == day.adaptedMinutes ? "Stays \(Format.minutes(day.adaptedMinutes))"
                     : "\(Format.minutes(day.adaptedMinutes)) → \(Format.minutes(day.nextMinutes))")
                    .font(.subheadline)
                Text("limit").font(.caption)
            }
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Use each day as bars, met or missed, under the limit in effect (solid) and the goal (dashed). The rows below it
/// give every number.
struct LimitGoalChart: View {
    /// Newest first.
    let days: [LimitGoalDay]

    var body: some View {
        // The last 30 days of the calendar, however few of them were judged.
        let first = DayKey(Date()).adding(days: -30)
        let shown = days.filter { $0.day >= first }.sorted { $0.day < $1.day }
        if !shown.isEmpty {
            Chart(shown) { day in
                let x = PlottableValue.value("Day", day.day.start(), unit: .day)
                BarMark(x: x, y: .value("Minutes", day.usedMinutes), width: .ratio(0.7))
                    .foregroundStyle(by: .value("What", day.isMet ? "Met" : "Missed"))
                    .cornerRadius(3)
                LineMark(x: x, y: .value("Minutes", day.adaptedMinutes), series: .value("Line", "Limit"))
                    .foregroundStyle(by: .value("What", "Limit"))
                    .interpolationMethod(.stepCenter)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                LineMark(x: x, y: .value("Minutes", day.goalMinutes), series: .value("Line", "Goal"))
                    .foregroundStyle(by: .value("What", "Goal"))
                    .interpolationMethod(.stepCenter)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            .chartForegroundStyleScale(["Met": Color.green, "Missed": Color.orange, "Limit": Color.accentColor,
                                        "Goal": Color.secondary])
            .chartYAxisLabel("min")
            .frame(height: 170)
            .padding(.vertical, 4)
        }
    }
}
