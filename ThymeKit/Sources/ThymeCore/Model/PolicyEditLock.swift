import Foundation

/// A kid's policy changes on a parent's phone only with the parent's face (PLAN.md §15.16): Face ID (Touch ID on a
/// phone with a home button) matches once, and more changes need nothing more until ScreenThyme leaves the foreground,
/// which locking the phone does too. A kid may know a parent's passcode, so it's asked for only on a phone that can't
/// check a face.
public enum PolicyEditLock {
    /// What the phone's Face ID or Touch ID can do now (`LAContext.canEvaluatePolicy`).
    public enum Biometry: Sendable, Hashable {
        case available
        /// Too many tries didn't match. Unlocking the phone with its passcode turns it back on.
        case lockedOut
        /// The phone has it, but ScreenThyme may not use it (Settings › Apps › ScreenThyme › Face ID, which asks
        /// nothing to turn off).
        case denied
        /// None on this phone, or none set up.
        case unavailable
    }

    public enum Check: Sendable, Hashable {
        case biometrics
        /// The phone's passcode, without Face ID or Touch ID.
        case passcode
        /// A phone without a passcode has nothing to check.
        case skip
        /// Not now, and why.
        case refused(String)
    }

    public static let lockedOutMessage = "Face ID is locked after too many tries. Lock your phone and unlock it with "
        + "its passcode, then save again."

    public static let deniedMessage = "Turn on Face ID for ScreenThyme in Settings › Apps › ScreenThyme, then try again."

    public static func check(biometry: Biometry, hasPasscode: Bool) -> Check {
        switch biometry {
        case .available: .biometrics
        case .lockedOut: .refused(lockedOutMessage)
        // Not the passcode instead: turning Face ID off for the app would be a way around it.
        case .denied: .refused(deniedMessage)
        case .unavailable: hasPasscode ? .passcode : .skip
        }
    }
}
