import Foundation

extension UsageSample {
    /// The samples without refetches: of a kid's samples of one item with the same start, a later one that holds an
    /// earlier one's seconds replaces it.
    ///
    /// The kid's `Sampler` takes each sample as the growth of Apple's hourly total for an item since its previous fetch,
    /// starting at that fetch (or at the hour's start, the first time it sees the hour). When a fetch's snapshot is
    /// lost after its samples were written (the extension stopped in between), the next fetch takes its difference
    /// from the same older snapshot: its sample has the same start and holds the lost fetch's seconds again, as
    /// Apple's totals only grow. Adding up both counts that use twice; the later alone has it all.
    ///
    /// A later sample with fewer seconds isn't a refetch, and both stay: before the Sampler placed an ended hour's late
    /// growth at the hour's end, that growth also started at the hour's start. A `MacUsage` piece is one record per
    /// item and start already. The survivors keep their order.
    public static func latestPerStart(_ samples: [UsageSample]) -> [UsageSample] {
        struct Key: Hashable {
            var kid: UUID
            var item: UUID
            var start: Date
        }
        var groups: [Key: [Int]] = [:]
        groups.reserveCapacity(samples.count)
        var shared = false
        for (index, sample) in samples.enumerated() {
            let key = Key(kid: sample.kidID, item: sample.itemID, start: sample.start)
            if groups[key] != nil { shared = true }
            groups[key, default: []].append(index)
        }
        guard shared else { return samples }
        var dropped = Set<Int>()
        for indices in groups.values where indices.count > 1 {
            // Oldest fetch first, so the outcome doesn't depend on the order samples were read in.
            var survivors: [Int] = []
            for index in indices.sorted(by: { samples[$0].isRefetched(by: samples[$1]) }) {
                let later = samples[index]
                survivors.removeAll { earlier in
                    let refetched = later.seconds + refetchSlack >= samples[earlier].seconds
                    if refetched { dropped.insert(earlier) }
                    return refetched
                }
                survivors.append(index)
            }
        }
        return samples.indices.filter { !dropped.contains($0) }.map { samples[$0] }
    }

    /// Apple's seconds are fetched apart and can round a little differently.
    static let refetchSlack = 1.5

    /// Whether `other`, a sample of the same item with the same start, came from a later fetch than this one: the
    /// later report (or end, on samples from before `reportedAt`), then the more seconds, then the id.
    func isRefetched(by other: UsageSample) -> Bool {
        let mine = reportedAt ?? end
        let theirs = other.reportedAt ?? other.end
        if mine != theirs { return theirs > mine }
        if seconds != other.seconds { return other.seconds > seconds }
        return other.id.uuidString > id.uuidString
    }
}
