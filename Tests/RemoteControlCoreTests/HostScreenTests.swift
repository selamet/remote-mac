import Foundation
import Testing
@testable import RemoteControlCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func status(sharing: Bool = true, screen: Bool = true, accessibility: Bool = true) -> HostSnapshot {
    HostSnapshot(version: "1.0", sharing: sharing, screenRecording: screen, accessibility: accessibility, listening: sharing && screen && accessibility,
                 name: "mini.local", address: "192.168.1.20", link: "remotemac://pair?n=mini.local&k=ABCD")
}

@Suite struct HostScreenTests {
    @Test func aSharedMacShowsItsCodeLinkAndKeys() {
        let lines = HostScreen.render(status(), now: now, color: false)
        #expect(lines[0].contains("Remote Mac") && lines[0].contains("● sharing"))
        #expect(lines[1].contains("mini.local · 192.168.1.20"))
        #expect(lines.contains("  remotemac://pair?n=mini.local&k=ABCD"))
        #expect(lines.contains { $0.contains("▀") || $0.contains("█") })
        #expect(lines.contains("  Session   none"))
        #expect(lines.last == "  " + HostScreen.keys)
        #expect(lines.allSatisfy { HostScreen.visibleWidth($0) <= 80 || $0.contains("://") || $0.contains("█") || $0.contains("▀") })
    }

    @Test func theQRCarriesTheAppLinkWhileTheShareableLinkIsShown() {
        var state = status()
        state.link = "https://remotemac.selamet.dev/pair#n=mini.local&k=ABCD"
        state.qr = "remotemac://pair?n=mini.local&k=ABCD"
        let lines = HostScreen.render(state, now: now, color: false)
        #expect(lines.contains("  https://remotemac.selamet.dev/pair#n=mini.local&k=ABCD"))
        let qr = TerminalQR("remotemac://pair?n=mini.local&k=ABCD")!.lines(color: false).map { "  " + $0 }
        let start = lines.firstIndex(of: qr[1]).map { $0 - 1 }
        #expect(start.map { Array(lines[$0..<($0 + qr.count)]) } == qr)
    }

    @Test func aDeviceWaitingForAnAnswerIsShownWithItsCode() {
        var state = status()
        state.pending = [.init(id: "abc", device: "iPad Pro", code: "0421")]
        let lines = HostScreen.render(state, now: now, color: false)
        #expect(lines.contains("  ┃ iPad Pro wants to connect. Both screens show 0421."))
        #expect(lines.contains("  ┃ [a] allow   [d] deny"))
    }

    @Test func aRequestThroughTheAccountHasNoCodeToCompare() {
        var state = status()
        state.pending = [.init(id: "intro-1", device: "Ayşe's iPad (ayse@example.com)", code: "")]
        let lines = HostScreen.render(state, now: now, color: false)
        #expect(lines.contains("  ┃ Ayşe's iPad (ayse@example.com) asks through your account to connect."))
    }

    @Test func aSessionShowsWhoAndForHowLong() {
        var state = status()
        state.session = .init(device: "Selamet's iPhone", since: now.addingTimeInterval(-754))
        state.trusted = [.init(id: "aa", name: "Selamet's iPhone", added: now), .init(id: "bb", name: "iPad", added: now)]
        let lines = HostScreen.render(state, now: now, color: false)
        #expect(lines[0].contains("● in use"))
        #expect(lines.contains("  Session   Selamet's iPhone · 12 min"))
        #expect(lines.contains("  Trusted   Selamet's iPhone, iPad"))
    }

    @Test func withoutPermissionsItSaysWhichAreMissingAndShowsNoCode() {
        let lines = HostScreen.render(status(screen: false), now: now, color: false)
        #expect(lines.contains { $0.contains("✗  Screen Recording") })
        #expect(lines.contains { $0.contains("✓  Accessibility") })
        #expect(lines.contains { $0.hasPrefix("  [p] open the settings again") })
        #expect(!lines.contains { $0.contains("remotemac://") })
        let summary = HostScreen.summary(status(screen: false, accessibility: false), now: now)
        #expect(summary.contains { $0.contains("Screen Recording and Accessibility") })
    }

    @Test func sharingOffOffersToStart() {
        let lines = HostScreen.render(status(sharing: false), now: now, color: false)
        #expect(lines[0].contains("○ sharing off"))
        #expect(lines.contains("  [s] start sharing   [q] quit"))
    }

    @Test func aNewerVersionIsMentionedOnTheScreenAndInTheStatus() {
        var state = status()
        state.update = "0.4.0"
        #expect(HostScreen.render(state, now: now, color: false).contains("  ↑ Remote Mac 0.4.0 is out. Install it with: remote-mac update"))
        #expect(HostScreen.summary(state, now: now).contains("Remote Mac 0.4.0 is out. Install it with: remote-mac update"))
        #expect(!HostScreen.render(status(), now: now, color: false).contains { $0.contains("is out") })
    }

    @Test func theKeysWrapOnANarrowTerminalAndColourAddsNoWidth() {
        let narrow = HostScreen.render(status(screen: false), now: now, color: true, width: 50)
        #expect(narrow.allSatisfy { HostScreen.visibleWidth($0) <= 78 })
        let keyLines = narrow.filter { $0.contains("[0m") && ($0.contains(" q ") || $0.contains(" p ")) }
        #expect(keyLines.allSatisfy { HostScreen.visibleWidth($0) <= 50 })
        #expect(keyLines.count >= 2)
        let banner = HostScreen.render(status(), now: now, color: true, width: 60).prefix(3)
        #expect(Set(banner.map(HostScreen.visibleWidth)).count == 1)
    }

    @Test(arguments: [(5.0, "5 s"), (59.9, "59 s"), (60, "1 min"), (3599, "59 min"), (3600, "1 h"), (7500, "2 h 5 min")])
    func durationsReadNaturally(seconds: TimeInterval, text: String) {
        #expect(HostScreen.duration(seconds) == text)
    }

    @Test func statusAndDevicesAreShortLines() {
        var state = status()
        state.pending = [.init(id: "abc", device: "iPad", code: "0421")]
        state.trusted = [.init(id: "0123456789abcdef", name: "iPhone", added: now)]
        let summary = HostScreen.summary(state, now: now)
        #expect(summary.first == "Remote Mac · sharing   mini.local · 192.168.1.20")
        #expect(summary.contains("Waiting: iPad wants to connect. Both screens show 0421. (remote-mac allow abc)"))
        #expect(HostScreen.devices(state) == ["0123456789ab  2027-01-15  iPhone"])
        #expect(HostScreen.devices(status()) == ["No trusted devices."])
    }
}
