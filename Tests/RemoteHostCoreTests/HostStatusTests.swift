import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

final class FakeStatusSource: HostStatusSource, @unchecked Sendable {
    private let lock = NSLock()
    private var value = HostStatus(cpu: 12, memory: 40, thermal: 0)
    func set(_ status: HostStatus) { lock.lock(); value = status; lock.unlock() }
    func sample() -> HostStatus { lock.lock(); defer { lock.unlock() }; return value }
}

@Suite struct HostStatusTests {
    @Test func processorLoadIsTheBusyShareOfTheTicksBetweenTwoSamples() {
        // user, system, idle, nice
        let before = CPUTicks(user: 100, system: 50, idle: 800, nice: 50)
        let after = CPUTicks(user: 160, system: 70, idle: 900, nice: 70)
        // busy grew by 60 + 20 + 20 = 100 of 200 ticks.
        #expect(CPUTicks.percent(from: before, to: after) == 50)
    }

    @Test func noTicksBetweenSamplesMeansNoLoadRatherThanACrash() {
        let ticks = CPUTicks(user: 1, system: 1, idle: 1, nice: 1)
        #expect(CPUTicks.percent(from: ticks, to: ticks) == 0)
    }

    @Test func aCounterThatWentBackwardsIsTreatedAsNoLoad() {
        let before = CPUTicks(user: 500, system: 500, idle: 500, nice: 0)
        let after = CPUTicks(user: 10, system: 10, idle: 10, nice: 0)
        #expect(CPUTicks.percent(from: before, to: after) == 0)
    }

    @Test func statusMessageRoundTrips() throws {
        let message = ControlMessage.hostStatus(HostStatus(cpu: 87, memory: 63, thermal: 2))
        #expect(try ControlMessage(decoding: message.encoded()) == message)
    }

    @Test func valuesAreKeptInRange() {
        let status = HostStatus(cpu: 250, memory: 101, thermal: 9)
        #expect(status.cpu == 100 && status.memory == 100 && status.thermal == 3)
    }

    @Test func theMacReportsItsStateDuringASession() async {
        let source = FakeStatusSource()
        let h = SessionHarness(statusSource: source)
        await h.handshake()
        var seen: [ControlMessage] = []
        #expect(await eventually { seen += h.received(); return seen.contains(.hostStatus(HostStatus(cpu: 12, memory: 40, thermal: 0))) })
        source.set(HostStatus(cpu: 90, memory: 41, thermal: 1))
        #expect(await eventually { seen += h.received(); return seen.contains(.hostStatus(HostStatus(cpu: 90, memory: 41, thermal: 1))) })
        await h.session.connectionClosed()
    }

    @Test func aDeviceWaitingForApprovalLearnsNothingAboutTheMac() async {
        let h = SessionHarness(statusSource: FakeStatusSource(), trusted: [], answer: { try? await Task.sleep(for: .seconds(5)); return false })
        await h.handshake()
        try? await Task.sleep(for: .milliseconds(150))
        #expect(h.received() == [.approvalPending])
        await h.session.connectionClosed()
    }
}
