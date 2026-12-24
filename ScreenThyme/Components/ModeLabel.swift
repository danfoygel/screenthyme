import SwiftUI
import ThymeCore

/// The scheduled policy (a mode, in the code) a kid is in now (PLAN.md "Schedule and modes"), until when, and the
/// ones scheduled now that aren't in effect because the phone isn't where they apply: on a kid's card, the kid's Schedule screen and the kid's own phone.
/// A parent's override (PLAN.md "Overrides") shows in its place.
struct ModeLabel: View {
    let now: ModeNow
    /// The family's policies, for the color of an override's.
    let policies: [UUID: FamilyPolicy]
    let placeName: (UUID) -> String

    var body: some View {
        if let override = now.override {
            OverrideLabel(override: override, color: now.familyPolicy(policies: policies)?.color)
        } else {
            modeLabel
        }
    }

    private var modeLabel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(now.name).bold() + Text(now.inEffect.map { " until \(Format.time($0.end))" } ?? "")
            } icon: {
                Image(systemName: now.inEffect == nil ? "circle.dashed" : "calendar.badge.clock")
            }
            .foregroundStyle(now.inEffect == nil ? Color.secondary : Color.accentColor)
            ForEach(now.elsewhere, id: \.scheduled.mode.id) { other in
                Text(Self.elsewhere(other, placeName: placeName))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// "Skiing is scheduled, but not within 2 mi of Resort", or "…, but where the phone is isn't known".
    static func elsewhere(_ other: ModeNow.Elsewhere, placeName: (UUID) -> String) -> String {
        let mode = other.scheduled.mode
        guard !other.locationUnknown, let fence = mode.geofence else {
            return "\(mode.name) is scheduled, but where the phone is isn't known"
        }
        return "\(mode.name) is scheduled, but not \(fence.text(name: placeName(fence.place)))"
    }
}

/// A parent's override, in place of the schedule: "Homework until 8:00 PM", applied by whom, in its policy's color
/// (orange without one).
struct OverrideLabel: View {
    let override: PolicyOverride
    /// The policy's name now, when known (it may have been renamed since).
    var name: String?
    let color: PolicyColor?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(name ?? override.name).bold() + Text(" " + Self.until(override))
            } icon: {
                Image(systemName: "star.circle.fill")
            }
            .foregroundStyle(color?.color ?? .orange)
            Text("Applied by \(override.by), in place of the schedule")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// "until 8:00 PM", "until Sat 9:00 AM", or "until a parent ends it".
    static func until(_ override: PolicyOverride, now: Date = Date()) -> String {
        guard let end = override.end else { return "until a parent ends it" }
        return Calendar.current.isDate(end, inSameDayAs: now) ? "until \(Format.time(end))"
            : "until \(end.formatted(.dateTime.weekday(.abbreviated))) \(Format.time(end))"
    }
}

/// The mode the kid is in now, on the kid's own phone, from its own location events and the family's places; nothing
/// without a schedule.
struct KidModeRow: View {
    let schedule: Schedule
    @State private var now: ModeNow?
    /// The family policies `now` was worked out with.
    @State private var policies: [UUID: FamilyPolicy] = [:]

    var body: some View {
        Group {
            if let now { ModeLabel(now: now, policies: policies, placeName: Self.placeName) }
        }
        // Again each minute while shown, so a mode starting or ending with the app open shows.
        .task(id: schedule) {
            while !Task.isCancelled {
                policies = AppGroup.familyPolicies()
                now = compute()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func compute() -> ModeNow? {
        let date = Date()
        guard !schedule.modes.isEmpty || schedule.override(at: date, policies: policies) != nil else { return nil }
        let since = date.addingTimeInterval(-Double(LocationDay.lookbackDays) * 86_400)
        let events = AppGroup.placeEvents.readAll().filter { $0.at >= since }
        let places = AppGroup.familyPlaces()?.places ?? []
        return schedule.now(at: date, location: KnownLocation.latest(events: events, places: places, now: date),
                            places: places, policies: policies)
    }

    private static func placeName(_ id: UUID) -> String {
        AppGroup.familyPlaces()?.places.first { $0.id == id }?.name ?? "a removed place"
    }
}
