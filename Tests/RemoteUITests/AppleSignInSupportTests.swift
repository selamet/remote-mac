import Testing
@testable import RemoteUI

#if os(macOS)
@Test func anAppSignedWithoutTheCapabilityDoesNotOfferAppleSignIn() {
    // The test runner carries no such entitlement, like a Mac app bundled without a profile.
    #expect(AppleSignInSupport.granted == false)
}
#endif
