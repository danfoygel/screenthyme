import Foundation

/// Times as every file and record holds them: whole milliseconds (`JSONEncoder.thyme`).
extension Date {
    /// The nearest whole millisecond: what this time is once it's saved and read back. Stamp a time that's kept in
    /// memory and compared with its saved copies (`Policy.updatedAt`) with it, so the two are equal.
    public var wholeMilliseconds: Date {
        Date(timeIntervalSinceReferenceDate: (timeIntervalSinceReferenceDate * 1000).rounded() / 1000)
    }

    /// How far apart two copies of one save's time can be. Builds before times were rounded cut them short, losing up
    /// to a millisecond on the first save and up to 2 more as the copy was read and saved again.
    static let savedCopySlack: TimeInterval = 0.003

    /// Whether this is the time of a later save than `other`, not another copy of the same save's time.
    public func isLaterSave(than other: Date) -> Bool {
        timeIntervalSince(other) > Self.savedCopySlack
    }
}
