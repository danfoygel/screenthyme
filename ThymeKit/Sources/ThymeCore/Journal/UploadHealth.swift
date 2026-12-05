import Foundation

/// How the kid phone's uploads are going, kept in the App Group (`upload-health.json`) by the app and the monitor
/// extension, which both upload. It decides which failures go in the journal as notes, so a failing upload says which
/// step failed and why without filling the journal: each kind of failure (process, step and error kind) once, again
/// every `renoteInterval` while it keeps happening, and once when uploads work again. Kinds that take turns (the
/// extension's timeout, then the same upload's error) are each limited on their own.
public struct UploadHealth: Codable, Equatable, Sendable {
    /// Which process uploaded.
    public enum Caller: String, Codable, Sendable {
        case app
        case `extension`
    }

    public struct Failure: Codable, Equatable, Sendable {
        public var caller: Caller
        /// The upload's step (`"samples"`) and how many records it was sending.
        public var step: String
        public var records: Int
        /// What kind of error, stable from one failure to the next (`"CKErrorDomain 4"`, `"timeout"`): a change of
        /// kind is noted at once.
        public var kind: String
        /// The error as it printed, cut to `detailLimit`.
        public var detail: String
        public var at: Date
    }

    public static let renoteInterval: TimeInterval = 15 * 60
    public static let detailLimit = 300

    public var lastSuccessAt: Date?
    /// The first failure since the last success, and how many uploads failed since: an upload that timed out and then
    /// failed counts once.
    public var failingSince: Date?
    public var failures = 0
    public var lastFailure: Failure?
    /// When each kind of failure (`signature`) was last written to the journal, within the last `renoteInterval`;
    /// kept across successes, so a failure that comes and goes is still noted once an interval.
    public var notedAt: [String: Date] = [:]
    /// Whether a failure was written to the journal since the last success.
    public var notedSinceSuccess = false

    public init() {}

    /// Counts a failure, and returns the journal note for it, unless the same kind of failure was noted in the last
    /// `renoteInterval`.
    /// - Parameter counted: this upload was already counted, when the extension stopped waiting for it.
    public mutating func failed(_ caller: Caller, step: String, records: Int, kind: String, detail: String,
                                counted: Bool = false, at now: Date) -> String? {
        let failure = Failure(caller: caller, step: step, records: records, kind: kind,
                              detail: String(detail.prefix(Self.detailLimit)), at: now)
        if failingSince == nil { failingSince = now }
        if !counted || failures == 0 { failures += 1 }
        lastFailure = failure
        // Forget kinds noted long ago (or in the future: the clock was changed), so the list stays short.
        notedAt = notedAt.filter { now >= $0.value && now.timeIntervalSince($0.value) < Self.renoteInterval }
        let signature = Self.signature(failure)
        guard notedAt[signature] == nil else { return nil }
        notedAt[signature] = now
        notedSinceSuccess = true
        var note = kind == Self.timeoutKind
            ? "upload not done after \(detail), at \(step) (\(records) records, \(caller.rawValue))"
            : "upload failed at \(step) (\(records) records, \(caller.rawValue)): \(failure.detail)"
        if failures > 1, let since = failingSince {
            note += "; \(failures) failures in \(Self.minutes(now.timeIntervalSince(since))) min"
        }
        return note
    }

    /// The extension stopped waiting for its upload, which may still finish (or fail) while iOS keeps it running.
    public mutating func timedOut(_ caller: Caller, step: String, records: Int, after wait: TimeInterval,
                                  at now: Date) -> String? {
        failed(caller, step: step, records: records, kind: Self.timeoutKind, detail: "\(Int(wait)) s", at: now)
    }

    /// Records a whole upload that worked, and returns a note saying uploads work again after a noted failure.
    public mutating func succeeded(_ caller: Caller, at now: Date) -> String? {
        defer {
            lastSuccessAt = now
            failingSince = nil
            failures = 0
            notedSinceSuccess = false
        }
        guard notedSinceSuccess, let since = failingSince else { return nil }
        return "upload worked again (\(caller.rawValue)) after \(failures) \(failures == 1 ? "failure" : "failures")"
            + " in \(Self.minutes(now.timeIntervalSince(since))) min"
    }

    /// For a bug report: whether uploads work, and if not, since when and what failed last.
    public func summary(formatting date: (Date) -> String) -> String {
        guard let since = failingSince, let last = lastFailure else {
            return lastSuccessAt.map { "working, last at \(date($0))" } ?? "none yet"
        }
        let what = last.kind == Self.timeoutKind ? "not done after \(last.detail)" : last.detail
        return "failing since \(date(since)), \(failures) \(failures == 1 ? "time" : "times"); last at \(date(last.at)),"
            + " \(last.step) (\(last.records) records, \(last.caller.rawValue)): \(what)"
    }

    static let timeoutKind = "timeout"

    /// Which failures count as the same kind: the same process, step and error kind.
    static func signature(_ failure: Failure) -> String {
        "\(failure.caller.rawValue)|\(failure.step)|\(failure.kind)"
    }

    static func minutes(_ interval: TimeInterval) -> Int { max(0, Int((interval / 60).rounded())) }
}
