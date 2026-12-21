import Foundation
import Testing
@testable import RemoteHostCore

private final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_000_000)
}

private func passes(_ clock: Clock) -> GuestPasses {
    GuestPasses(unusedLifetime: 180, reconnectGrace: 60, now: { clock.now })
}

private let guest = Data(repeating: 1, count: 32)
private let other = Data(repeating: 2, count: 32)

@Test func aPassLetsItsDeviceInAndNobodyElse() {
    let clock = Clock(), passes = passes(clock)
    #expect(!passes.allows(guest))
    passes.grant(guest)
    #expect(passes.allows(guest))
    #expect(!passes.allows(other))
}

@Test func aPassNobodyUsedRunsOut() {
    let clock = Clock(), passes = passes(clock)
    passes.grant(guest)
    clock.now += 181
    #expect(!passes.allows(guest))
}

@Test func aPassLastsAsLongAsTheSession() {
    let clock = Clock(), passes = passes(clock)
    passes.grant(guest)
    passes.sessionBegan(guest)
    clock.now += 3 * 3600
    #expect(passes.allows(guest))
}

@Test func aDroppedSessionCanComeBackForAMoment() {
    let clock = Clock(), passes = passes(clock)
    passes.grant(guest)
    passes.sessionBegan(guest)
    clock.now += 600
    passes.sessionEnded()
    clock.now += 30
    #expect(passes.allows(guest))
    passes.sessionBegan(guest)
    clock.now += 600
    #expect(passes.allows(guest))
}

@Test func afterTheSessionIsOverThePassIsGone() {
    let clock = Clock(), passes = passes(clock)
    passes.grant(guest)
    passes.sessionBegan(guest)
    passes.sessionEnded()
    clock.now += 61
    #expect(!passes.allows(guest))
    // And it does not come back by itself.
    clock.now -= 61
    #expect(!passes.allows(guest))
}

@Test func aSessionOfADeviceWithoutAPassChangesNothing() {
    let clock = Clock(), passes = passes(clock)
    passes.sessionBegan(other)
    passes.sessionEnded()
    #expect(!passes.allows(other))
    passes.grant(guest)
    passes.sessionBegan(other)
    passes.sessionEnded()
    #expect(passes.allows(guest))
}

@Test func takingAPassBackEndsItAtOnce() {
    let clock = Clock(), passes = passes(clock)
    passes.grant(guest)
    passes.sessionBegan(guest)
    passes.revoke(guest)
    #expect(!passes.allows(guest))
    passes.grant(guest)
    passes.grant(other)
    passes.revokeAll()
    #expect(!passes.allows(guest) && !passes.allows(other))
}

@Test func theGuestInSessionIsKnown() {
    let clock = Clock(), passes = passes(clock)
    passes.grant(guest)
    #expect(!passes.isGuest(guest))
    passes.sessionBegan(guest)
    #expect(passes.isGuest(guest))
    #expect(!passes.isGuest(other))
}
