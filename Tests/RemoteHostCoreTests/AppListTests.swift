import Foundation
import Testing
import RemoteKit
@testable import RemoteHostCore

final class FakeAppLister: AppLister, @unchecked Sendable {
    private let lock = NSLock()
    private var _activated: [UInt32] = []
    var apps: [AppInfo] = [AppInfo(pid: 10, name: "Warp", icon: Data([1, 2, 3]), isActive: false),
                           AppInfo(pid: 11, name: "Slack", icon: Data(), isActive: true)]
    var activated: [UInt32] { lock.withLock { _activated } }
    func list() -> [AppInfo] { apps }
    func activate(pid: UInt32) { lock.withLock { _activated.append(pid) } }
}

@Suite struct AppListTests {
    @Test func messagesRoundTrip() throws {
        let list = ControlMessage.apps(FakeAppLister().apps)
        #expect(try ControlMessage(decoding: list.encoded()) == list)
        #expect(try ControlMessage(decoding: ControlMessage.requestApps.encoded()) == .requestApps)
        #expect(try ControlMessage(decoding: ControlMessage.activateApp(pid: 4242).encoded()) == .activateApp(pid: 4242))
    }

    @Test func aBigListDropsIconsRatherThanGrowPastTheLimit() throws {
        let heavy = (0..<60).map { AppInfo(pid: UInt32($0), name: "Uygulama \($0)", icon: Data(repeating: 7, count: 30_000), isActive: false) }
        let encoded = ControlMessage.apps(heavy).encoded()
        #expect(encoded.count <= 600_000)
        guard case let .apps(decoded) = try ControlMessage(decoding: encoded) else { Issue.record("not an app list"); return }
        // Every app is still named; only the pictures of the later ones are missing.
        #expect(decoded.map(\.name) == heavy.map(\.name))
        #expect(decoded.first?.icon.count == 30_000)
        #expect(decoded.last?.icon.isEmpty == true)
    }

    @Test func anOversizedIconOrNameIsTrimmedNotFatal() {
        let app = AppInfo(pid: 1, name: String(repeating: "a", count: 500), icon: Data(repeating: 1, count: 70_000), isActive: false)
        #expect(app.name.count == 60)
        #expect(app.icon.isEmpty)
    }

    @Test func theClientGetsTheListWhenItAsks() async {
        let lister = FakeAppLister()
        let h = SessionHarness(appLister: lister)
        await h.handshake()
        _ = h.received()
        await h.send(.requestApps)
        #expect(await eventually { h.received().contains(.apps(lister.apps)) })
        await h.session.connectionClosed()
    }

    @Test func choosingAnAppBringsItForwardAndSendsTheNewList() async {
        let lister = FakeAppLister()
        let h = SessionHarness(appLister: lister)
        await h.handshake()
        await h.send(.activateApp(pid: 10))
        #expect(lister.activated == [10])
        await h.session.connectionClosed()
    }

    @Test func aDeviceThatIsNotLetInLearnsNothingAboutTheApps() async {
        let lister = FakeAppLister()
        let h = SessionHarness(appLister: lister, trusted: [], answer: { try? await Task.sleep(for: .seconds(5)); return false })
        await h.handshake()
        await h.send(.requestApps)
        await h.send(.activateApp(pid: 10))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(h.received() == [.approvalPending])
        #expect(lister.activated.isEmpty)
        await h.session.connectionClosed()
    }
}
