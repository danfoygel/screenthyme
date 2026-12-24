import Foundation
import Testing
@testable import ThymeCore

/// Times stay the same however often they're saved and read back.
struct SavedTimeTests {
    func saved(_ date: Date) throws -> String {
        String(decoding: try JSONEncoder.thyme.encode([date]), as: UTF8.self)
    }

    func read(_ json: String) throws -> Date {
        try JSONDecoder.thyme.decode([Date].self, from: Data(json.utf8))[0]
    }

    @Test func everyMillisecondReadsBackTheSame() throws {
        for millisecond in 0..<1000 {
            let json = "[\"2026-11-14T03:34:09.\(String(format: "%03d", millisecond))Z\"]"
            let date = try read(json)
            #expect(try saved(date) == json)
            #expect(date == date.wholeMilliseconds)
        }
    }

    @Test(arguments: [0.051, 0.352, 0.677, 0.874])
    func aStampedTimeEqualsItsSavedCopy(fraction: Double) throws {
        let stamp = at(3, 34, 9 + fraction + 0.0004).wholeMilliseconds
        #expect(try read(saved(stamp)) == stamp)
        #expect(try saved(stamp) == "[\"2026-11-14T03:34:09.\(String(format: "%03d", Int((fraction * 1000).rounded())))Z\"]")
    }

    @Test func anUnroundedTimeIsSavedAsTheNearestMillisecond() throws {
        #expect(try saved(at(3, 34, 9.6774)) == "[\"2026-11-14T03:34:09.677Z\"]")
        #expect(try saved(at(3, 34, 9.6776)) == "[\"2026-11-14T03:34:09.678Z\"]")
        #expect(try saved(at(3, 34, 9.9996)) == "[\"2026-11-14T03:34:10.000Z\"]")
    }

    @Test func timesWithoutFractionsStillRead() throws {
        #expect(try read("[\"2026-11-14T03:34:09Z\"]") == at(3, 34, 9))
        #expect(try read(saved(.distantPast)) == .distantPast)
    }

    @Test func copiesOfOneSaveAreNotLaterSaves() {
        let save = at(14, 0, 0.051)
        #expect(!save.isLaterSave(than: save))
        #expect(!save.isLaterSave(than: save - 0.002))
        #expect(!(save - 0.002).isLaterSave(than: save))
        #expect(save.isLaterSave(than: save - 0.01))
        #expect(!(save - 0.01).isLaterSave(than: save))
        #expect(save.isLaterSave(than: .distantPast))
    }
}
