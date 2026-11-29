import Foundation
import Testing
@testable import ThymeCore

struct AppIconTests {
    let kid = UUID(), otherKid = UUID()
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let image = Data([0xFF, 0xD8, 0xFF, 0xE0])

    func app(_ identifier: String, kid: UUID? = nil) -> TrackedItem {
        TrackedItem(kidID: kid ?? self.kid, kind: .app, identifier: identifier, firstSeen: start)
    }

    @Test func keyByKindAndIdentifier() {
        let music = app("com.apple.Music")
        let site = TrackedItem(kidID: kid, kind: .domain, identifier: "www.youtube.com", firstSeen: start)
        #expect(AppIcons.key(for: music, items: [:]) == "app:com.apple.Music")
        // Every kid's item for the same app has the same key.
        #expect(AppIcons.key(for: app("com.apple.Music", kid: otherKid), items: [:]) == "app:com.apple.Music")
        #expect(AppIcons.key(for: site, items: [:]) == "domain:www.youtube.com")
        let category = TrackedItem(kidID: kid, kind: .category, identifier: "Social", firstSeen: start)
        #expect(AppIcons.key(for: category, items: [:]) == nil)
        // The record's id is stable and differs by kind.
        #expect(AppIcon(kind: .app, identifier: "x", image: image).id == AppIcon(kind: .app, identifier: "x", image: nil).id)
        #expect(AppIcon(kind: .app, identifier: "x", image: image).id != AppIcon(kind: .domain, identifier: "x", image: image).id)
    }

    @Test func scannedItemUsesItsMatch() {
        let music = app("com.apple.Music")
        var scanned = TrackedItem(kidID: kid, kind: .app, identifier: TrackedItem.scannedPrefix + "abc", firstSeen: start)
        scanned.match = music.id
        let items = [music.id: music, scanned.id: scanned]
        #expect(AppIcons.key(for: scanned, items: items) == "app:com.apple.Music")
        #expect(AppIcons.target(for: scanned, items: items)?.identifier == "com.apple.Music")
    }

    @Test func unmatchedScannedItemHasNone() {
        let scanned = TrackedItem(kidID: kid, kind: .app, identifier: TrackedItem.scannedPrefix + "abc", firstSeen: start)
        #expect(AppIcons.key(for: scanned, items: [scanned.id: scanned]) == nil)
        var dangling = scanned
        dangling.match = UUID()
        #expect(AppIcons.key(for: dangling, items: [dangling.id: dangling]) == nil)
    }

    @Test func newestRecordWinsAndAppleIconsDrop() {
        let old = AppIcon(kind: .app, identifier: "com.apple.Music", image: Data([1]), updatedAt: start)
        let new = AppIcon(kind: .app, identifier: "com.apple.Music", image: Data([2]), updatedAt: start + 60)
        #expect(AppIcons.images([new, old]) == ["app:com.apple.Music": Data([2])])
        let reset = AppIcon(kind: .app, identifier: "com.apple.Music", image: nil, updatedAt: start + 120)
        #expect(AppIcons.images([old, reset, new]).isEmpty)
    }

    @Test func squareCropIsCentered() {
        #expect(AppIcons.squareCrop(width: 400, height: 300) == (50, 0, 300))
        #expect(AppIcons.squareCrop(width: 300, height: 500) == (0, 100, 300))
        #expect(AppIcons.squareCrop(width: 128, height: 128) == (0, 0, 128))
    }

    @Test func codableRoundTrip() throws {
        for icon in [AppIcon(kind: .app, identifier: "com.apple.Music", image: image, updatedAt: start),
                     AppIcon(kind: .domain, identifier: "www.youtube.com", image: nil, updatedAt: start)] {
            let decoded = try JSONDecoder.thyme.decode(AppIcon.self, from: JSONEncoder.thyme.encode(icon))
            #expect(decoded == icon)
        }
    }
}
