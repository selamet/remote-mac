import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

@Suite struct WorkWatcherTests {
    /// Feeds one sample every two seconds and collects what the watcher reports.
    private func run(_ loads: [UInt8], watcher: inout WorkWatcher) -> [Int] {
        var finished: [Int] = []
        for load in loads {
            if let seconds = watcher.sample(cpu: load, after: 2) { finished.append(seconds) }
        }
        return finished
    }

    @Test func aLongHeavyJobIsReportedOnceItSettles() {
        var watcher = WorkWatcher()
        // 60 s busy, then quiet.
        let finished = run(Array(repeating: 90, count: 30) + [5, 4, 6, 5, 5], watcher: &watcher)
        #expect(finished == [60])
    }

    @Test func aShortBurstIsNotAJob() {
        var watcher = WorkWatcher()
        #expect(run(Array(repeating: 95, count: 10) + Array(repeating: 3, count: 10), watcher: &watcher).isEmpty)
    }

    @Test func aBriefPauseDoesNotEndTheJob() {
        var watcher = WorkWatcher()
        // Linking: busy, two quiet samples, busy again, then really done.
        let loads = Array(repeating: UInt8(85), count: 20) + [10, 12] + Array(repeating: UInt8(85), count: 10) + [5, 5, 5, 5]
        #expect(run(loads, watcher: &watcher) == [64])
    }

    @Test func eachJobIsReportedOnce() {
        var watcher = WorkWatcher()
        let job = Array(repeating: UInt8(90), count: 30) + Array(repeating: UInt8(5), count: 10)
        #expect(run(job + job, watcher: &watcher) == [60, 60])
    }

    @Test func aMacThatIsOnlyModeratelyBusyIsNotWorking() {
        var watcher = WorkWatcher()
        #expect(run(Array(repeating: 35, count: 60) + Array(repeating: 5, count: 10), watcher: &watcher).isEmpty)
    }

    @Test func messageRoundTrips() throws {
        #expect(try ControlMessage(decoding: ControlMessage.workFinished(seconds: 754).encoded()) == .workFinished(seconds: 754))
    }

    @Test func theClientIsToldWhenTheMacSettles() async {
        let source = FakeStatusSource()
        source.set(HostStatus(cpu: 95, memory: 40, thermal: 0))
        // Tight limits so the test takes a fraction of a second.
        let h = SessionHarness(statusSource: source, workWatcher: WorkWatcher(busyAbove: 50, idleBelow: 25, minimumSeconds: 0.1, settleSamples: 2))
        await h.handshake()
        try? await Task.sleep(for: .milliseconds(250))
        source.set(HostStatus(cpu: 3, memory: 40, thermal: 0))
        var seen: [ControlMessage] = []
        #expect(await eventually {
            seen += h.received()
            return seen.contains { if case .workFinished = $0 { return true } else { return false } }
        })
        await h.session.connectionClosed()
    }
}
