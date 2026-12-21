import Foundation
import LocalAuthentication
import ThymeCore

/// Face ID before a parent's phone changes anything of the family's: a kid's policy, family policies, categories, app
/// names, icons and hiding, alerts, places, where bug reports go, an invitation to the family; before it gives more
/// time or unlocks a kid phone's parent controls (`PolicyEditLock`, PLAN.md §15.16). Not for this phone's own
/// settings, nor for what only takes away: declining a request, ending or shortening a grant, locking a kid's phone.
extension AppModel {
    /// Whether the change may go ahead now: asks for Face ID, unless it matched since ScreenThyme came to the
    /// foreground. A refusal says why in `message`; cancelling the prompt says nothing. `kidName`: whose Screen Time,
    /// or nil for every kid's; `reason` replaces the prompt's.
    func unlockPolicyEdits(kidName: String?, reason: String? = nil) async -> Bool {
        if policyEditsOpen { return true }
        if let checking = policyEditsChecking { return await checking.value }
        let reason = reason ?? "Confirm it's you to change \(kidName.map { "\($0)'s" } ?? "your kids'") Screen Time."
        let checking = Task { await checkOwner(reason: reason) }
        policyEditsChecking = checking
        let open = await checking.value
        policyEditsChecking = nil
        policyEditsOpen = open
        return open
    }

    func lockPolicyEdits() {
        policyEditsOpen = false
    }

    private func checkOwner(reason: String) async -> Bool {
        #if targetEnvironment(simulator)
        // The screen tour saves without anyone to answer a passcode prompt (a Simulator may have one set).
        if ProcessInfo.processInfo.arguments.contains("-screenTour") { return true }
        #endif
        let context = LAContext()
        var error: NSError?
        let biometry: PolicyEditLock.Biometry
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            biometry = .available
        } else {
            switch error?.code {
            case LAError.biometryLockout.rawValue: biometry = .lockedOut
            // `biometryType` names the phone's even when the app may not use it.
            case LAError.biometryNotAvailable.rawValue where context.biometryType != .none: biometry = .denied
            default: biometry = .unavailable
            }
        }
        var passcodeError: NSError?
        let hasPasscode = LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &passcodeError)
            || passcodeError?.code != LAError.passcodeNotSet.rawValue
        let policy: LAPolicy
        switch PolicyEditLock.check(biometry: biometry, hasPasscode: hasPasscode) {
        case .biometrics: policy = .deviceOwnerAuthenticationWithBiometrics
        case .passcode: policy = .deviceOwnerAuthentication
        case .skip: return true
        case let .refused(why):
            message = why
            return false
        }
        // No "Enter Password" after a face that didn't match: a kid may know the passcode.
        context.localizedFallbackTitle = ""
        do {
            return try await context.evaluatePolicy(policy, localizedReason: reason)
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel: break
            case .biometryLockout: message = PolicyEditLock.lockedOutMessage
            case .authenticationFailed: message = "Face ID didn't match, so nothing changed."
            default: show(error)
            }
            return false
        } catch {
            show(error)
            return false
        }
    }
}
