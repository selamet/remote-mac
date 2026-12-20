import Foundation
import Testing
import RemoteKit
@testable import RemoteClientCore

@Suite struct ReconnectPolicyTests {
    private let delays: [Duration] = [.seconds(1), .seconds(2), .seconds(4)]

    @Test func aSessionThatNeverStartedIsNotRetried() {
        var policy = ReconnectPolicy(delays: delays)
        #expect(policy.nextDelay(afterEnd: ClientTransport.unreachableMessage) == nil)
    }

    @Test func aDroppedSessionIsRetriedWithGrowingDelaysUntilTheyRunOut() {
        var policy = ReconnectPolicy(delays: delays)
        policy.streamed()
        #expect(policy.nextDelay(afterEnd: ClientTransport.lostMessage) == .seconds(1))
        #expect(policy.attempt == 1)
        // While retrying, the Mac may simply not be reachable yet.
        #expect(policy.nextDelay(afterEnd: ClientTransport.unreachableMessage) == .seconds(2))
        #expect(policy.nextDelay(afterEnd: ClientTransport.unreachableMessage) == .seconds(4))
        #expect(policy.nextDelay(afterEnd: ClientTransport.unreachableMessage) == nil)
    }

    @Test func gettingThePictureBackStartsTheCountAgain() {
        var policy = ReconnectPolicy(delays: delays)
        policy.streamed()
        _ = policy.nextDelay(afterEnd: ClientTransport.lostMessage)
        _ = policy.nextDelay(afterEnd: ClientTransport.unreachableMessage)
        policy.streamed()
        #expect(policy.attempt == 0)
        #expect(policy.nextDelay(afterEnd: ClientTransport.lostMessage) == .seconds(1))
    }

    @Test(arguments: [ByeReason.userQuit, .busy, .captureStopped, .authFailed, .protocolError, .denied, .approvalExpired])
    func anEndTheMacChoseIsNeverRetried(reason: ByeReason) {
        var policy = ReconnectPolicy(delays: delays)
        policy.streamed()
        #expect(policy.nextDelay(afterEnd: ClientTransport.message(for: reason)) == nil)
        // And it stays stopped: a later network error does not revive it.
        #expect(policy.nextDelay(afterEnd: ClientTransport.lostMessage) == nil)
    }

    @Test func givingUpStopsRetrying() {
        var policy = ReconnectPolicy(delays: delays)
        policy.streamed()
        _ = policy.nextDelay(afterEnd: ClientTransport.lostMessage)
        policy.reset()
        #expect(policy.nextDelay(afterEnd: ClientTransport.unreachableMessage) == nil)
    }
}
