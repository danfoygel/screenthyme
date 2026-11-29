import Foundation
import Testing
@testable import ThymeCore

struct InspectionTests {
    let roblox = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.roblox.robloxmobile", name: "Roblox",
                             firstSeen: dayStart)

    @Test func annotateNamesKnownIDsAndLeavesTheRest() {
        let unknown = UUID()
        let text = #"{"blocked":["\#(roblox.id.uuidString.lowercased())","\#(unknown)"],"kid":"\#(testKid.id)"}"#
        let out = Inspection.annotate(text, names: [roblox.id: "Roblox", testKid.id: "Emma"])
        #expect(out.contains("\(roblox.id.uuidString.lowercased()) (Roblox)"))
        #expect(out.contains("\(testKid.id) (Emma)"))
        #expect(out.contains("\"\(unknown)\""))
        #expect((try? JSONSerialization.jsonObject(with: Data(out.utf8))) != nil)
    }

    @Test func mirrorKeepsTheReadablePartsOfASnapshot() throws {
        // A snapshot as FamilyData writes it, with policies in a shape this build can't read.
        let kids = try JSONEncoder.thyme.encode([testKid.id: testKid])
        let items = try JSONEncoder.thyme.encode([roblox.id: roblox])
        let json = #"{"version":21,"kids":\#(String(decoding: kids, as: UTF8.self)),"items":\#(String(decoding: items, as: UTF8.self)),"policies":[1,2],"rules":[]}"#
        let mirror = try JSONDecoder.thyme.decode(Inspection.Mirror.self, from: Data(json.utf8))
        #expect(mirror.version == 21)
        #expect(mirror.kids[testKid.id]?.displayName == "Emma")
        #expect(mirror.names[roblox.id] == "Roblox")
        #expect(mirror.policies.isEmpty)
        #expect(mirror.unreadable == ["policies"])
    }
}
