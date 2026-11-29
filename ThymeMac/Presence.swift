import AppKit
import CoreGraphics
import IOKit.pwr_mgt
import ThymeCore

/// Whether someone's at the Mac (PLAN.md §20): unlocked, on the console, and recent input, or a process holding the
/// display awake (a video playing).
enum Presence {
    struct Reading: Sendable, Hashable {
        var secondsSinceInput: TimeInterval
        var locked: Bool
        var onConsole: Bool
        /// "<process>: <assertion name>" for each assertion keeping the display awake.
        var displayAssertions: [String]

        /// Why the Mac counts as in use or not, for the log.
        func verdict(idleAfter: TimeInterval, displayAsleep: Bool) -> (present: Bool, reason: String) {
            if displayAsleep { return (false, "display asleep") }
            if locked { return (false, "locked") }
            if !onConsole { return (false, "another user's session") }
            if secondsSinceInput < idleAfter { return (true, "input") }
            if !displayAssertions.isEmpty { return (true, "held awake: " + displayAssertions.joined(separator: ", ")) }
            return (false, "idle \(Int(secondsSinceInput)) s")
        }

        /// Where the use seen so far ends (`MacUsage.useEnd`).
        func useEnd(at now: Date, grace: TimeInterval, heldAwake: Date?) -> Date {
            MacUsage.useEnd(now: now, secondsSinceInput: secondsSinceInput, grace: grace,
                            heldAwakeNow: !displayAssertions.isEmpty, heldAwake: heldAwake)
        }
    }

    static func read() -> Reading {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        return Reading(secondsSinceInput: CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                                                  eventType: CGEventType(rawValue: ~0)!),
                       locked: session["CGSSessionScreenIsLocked"] as? Bool ?? false,
                       onConsole: session["kCGSSessionOnConsoleKey"] as? Bool ?? true,
                       displayAssertions: displayAssertions())
    }

    private static func displayAssertions() -> [String] {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
              let byProcess = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return byProcess.flatMap { pid, assertions -> [String] in
            guard pid.int32Value != ownPID else { return [] }
            let process = NSRunningApplication(processIdentifier: pid.int32Value)?.localizedName ?? "pid \(pid)"
            return assertions.compactMap { assertion in
                let type = assertion[kIOPMAssertionTypeKey] as? String ?? ""
                guard type == kIOPMAssertionTypePreventUserIdleDisplaySleep || type == "NoDisplaySleepAssertion" else { return nil }
                return "\(process): \(assertion[kIOPMAssertionNameKey] as? String ?? type)"
            }
        }.sorted()
    }
}
