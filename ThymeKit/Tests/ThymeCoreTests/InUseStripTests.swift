import Foundation
import Testing
@testable import ThymeCore

/// The Timeline's Phone in use row, the sum of the app bars below it.
struct InUseStripTests {
    let youtube = UUID(), roblox = UUID(), safari = UUID(), site = UUID()

    private func block(_ item: UUID, _ start: Date, _ end: Date, share: Double = 1) -> UsageBlock {
        UsageBlock(itemID: item, start: start, end: end, seconds: end.timeIntervalSince(start) * share)
    }

    @Test func filledExactlyWhereABarIs() {
        let result = InUseStrip.stretches([
            block(youtube, at(14, 0), at(14, 20)), block(roblox, at(14, 20), at(14, 30)),
            block(youtube, at(15, 0), at(15, 10)),
        ])
        // Bars that touch are one.
        #expect(result == [InUseStretch(start: at(14, 0), end: at(14, 30), intensity: 1),
                           InUseStretch(start: at(15, 0), end: at(15, 10), intensity: 1)])
        #expect(InUseStrip.stretches([]).isEmpty)
    }

    @Test func barsAtTheSameTimeAddUp() {
        let result = InUseStrip.stretches([
            block(youtube, at(14, 0), at(14, 20), share: 0.3), block(roblox, at(14, 10), at(14, 30), share: 0.4),
            block(safari, at(14, 15), at(14, 20), share: 0.9),
        ])
        #expect(result == [InUseStretch(start: at(14, 0), end: at(14, 10), intensity: 0.3),
                           InUseStretch(start: at(14, 10), end: at(14, 15), intensity: 0.7),
                           // Never more than full.
                           InUseStretch(start: at(14, 15), end: at(14, 20), intensity: 1),
                           InUseStretch(start: at(14, 20), end: at(14, 30), intensity: 0.4)])
    }

    @Test func aWebsitesUseIsntAddedToItsBrowsers() {
        let bars = [block(safari, at(14, 0), at(14, 20), share: 0.5), block(site, at(14, 0), at(14, 20), share: 0.4)]
        #expect(InUseStrip.stretches(bars, websites: [site])
                == [InUseStretch(start: at(14, 0), end: at(14, 20), intensity: 0.5)])
        // Drawn without its browser, it still fills the row.
        #expect(InUseStrip.stretches([bars[1]], websites: [site])
                == [InUseStretch(start: at(14, 0), end: at(14, 20), intensity: 0.4)])
    }

    /// Steady use of one app whose wakes iOS delivered late: 16 minutes with no fire, then all of them at once. The
    /// app's bar runs through, and so does the row.
    @Test func noGapUnderAnUnbrokenBarWhenWakesComeLate() {
        let fires = (1...20).map { FirePoint(minute: $0, at: at(14, $0)) }
            + [FirePoint(minute: 27, at: at(14, 28)), FirePoint(minute: 31, at: at(14, 47)),
               FirePoint(minute: 47, at: at(14, 48, 30))]
        var samples: [UsageSample] = []
        var last = at(14, 0)
        for fire in fires {
            samples.append(UsageSample(id: UUID(), kidID: testKid.id, itemID: youtube, day: testDay, start: last, end: fire.at,
                                       seconds: fire.at.timeIntervalSince(last), reportedAt: fire.at))
            last = fire.at
        }
        let timeline = Reconstructor.build(DayInput(dayStart: dayStart, total: fires, samples: samples))
        // The fires alone leave a gap.
        #expect(!timeline.inUse.contains { $0.start < at(14, 40) && $0.end > at(14, 30) })
        #expect(InUseStrip.stretches(CalendarLayout.visible(timeline.blocks))
                == [InUseStretch(start: at(14, 0), end: at(14, 48, 30), intensity: 1)])
    }
}
