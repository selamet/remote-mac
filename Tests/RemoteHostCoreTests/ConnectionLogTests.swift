import Foundation
import Testing
@testable import RemoteHostCore

@Suite struct ConnectionLogTests {
    private let phone = DeviceInfo(publicKey: Data(repeating: 1, count: 32), name: "Selamet'in iPhone'u")
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID().uuidString).json")
    }

    @Test func aSessionIsRecordedWithItsDeviceAndLength() {
        let log = ConnectionLogStore(url: nil)
        let id = log.begin(device: phone, at: t0)
        #expect(log.all.first?.ended == nil)
        log.end(id, at: t0.addingTimeInterval(125))
        let record = log.all[0]
        #expect(record.deviceName == "Selamet'in iPhone'u")
        #expect(record.started == t0)
        #expect(record.duration == 125)
    }

    @Test func theNewestSessionComesFirstAndOldOnesFallOff() {
        let log = ConnectionLogStore(url: nil, limit: 3)
        for i in 0..<5 {
            let id = log.begin(device: DeviceInfo(publicKey: Data(repeating: UInt8(i), count: 32), name: "Cihaz \(i)"), at: t0.addingTimeInterval(Double(i) * 60))
            log.end(id, at: t0.addingTimeInterval(Double(i) * 60 + 10))
        }
        #expect(log.all.map(\.deviceName) == ["Cihaz 4", "Cihaz 3", "Cihaz 2"])
    }

    @Test func theHistorySurvivesARestart() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let first = ConnectionLogStore(url: url)
        let id = first.begin(device: phone, at: t0)
        first.end(id, at: t0.addingTimeInterval(30))
        let open = first.begin(device: phone, at: t0.addingTimeInterval(100))
        _ = open
        let second = ConnectionLogStore(url: url)
        #expect(second.all.count == 2)
        #expect(second.all[1].duration == 30)
        // The app quit in the middle of that one: how long it lasted is not known.
        #expect(second.all[0].ended == nil)
    }

    @Test func clearingRemovesEverything() {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let log = ConnectionLogStore(url: url)
        _ = log.begin(device: phone, at: t0)
        log.clear()
        #expect(log.all.isEmpty)
        #expect(ConnectionLogStore(url: url).all.isEmpty)
    }

    @Test func endingAnUnknownSessionChangesNothing() {
        let log = ConnectionLogStore(url: nil)
        log.end(UUID(), at: t0)
        #expect(log.all.isEmpty)
    }

    @Test(arguments: [(5.0, "5 sn"), (59.4, "59 sn"), (60.0, "1 dk"), (3_599.0, "59 dk"), (3_600.0, "1 sa"), (5_400.0, "1 sa 30 dk")])
    func lengthsReadNaturally(seconds: Double, text: String) {
        #expect(ConnectionRecord.lengthText(seconds) == text)
    }
}
