import Testing
@testable import ThymeCore

struct PolicyEditLockTests {
    @Test func asksForAFaceWheneverThePhoneCanCheckOne() {
        // Not the passcode, which a kid may know.
        #expect(PolicyEditLock.check(biometry: .available, hasPasscode: true) == .biometrics)
    }

    @Test func refusesWhileFaceIDIsLockedOut() {
        #expect(PolicyEditLock.check(biometry: .lockedOut, hasPasscode: true)
            == .refused(PolicyEditLock.lockedOutMessage))
    }

    @Test func refusesWhileFaceIDIsTurnedOffForTheApp() {
        #expect(PolicyEditLock.check(biometry: .denied, hasPasscode: true) == .refused(PolicyEditLock.deniedMessage))
    }

    @Test func fallsBackToThePasscodeOnlyWithoutFaceID() {
        #expect(PolicyEditLock.check(biometry: .unavailable, hasPasscode: true) == .passcode)
        #expect(PolicyEditLock.check(biometry: .unavailable, hasPasscode: false) == .skip)
    }
}
