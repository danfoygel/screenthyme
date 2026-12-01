import SwiftUI
import ThymeCore

/// Colours for places on a kid's day (PLAN.md §19): a fixed colour for each of the day's top places by rank, grey for
/// any other. Not the kid's colour, which could match one. Charts that colour by place share it.
enum PlaceColors {
    static let ranked: [Color] = [.blue, .orange, .purple, .green, .brown]
    static let other: Color = .gray
    /// What the grey stands for in a legend.
    static let otherName = "Other places"

    /// `whereabouts`'s colour when `top` (most used first) holds it; grey otherwise.
    static func color(_ whereabouts: Whereabouts, in top: [Whereabouts]) -> Color {
        guard let index = top.firstIndex(of: whereabouts) else { return other }
        return ranked[index % ranked.count]
    }
}
