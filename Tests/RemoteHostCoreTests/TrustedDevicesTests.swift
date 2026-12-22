import Foundation
import Testing
@testable import RemoteHostCore

@Suite struct TrustedDevicesTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("trusted-\(UUID().uuidString)/devices.json")
    }

    @Test func anApprovedDeviceIsStillTrustedAfterARestart() {
        let url = temporaryFile()
        let key = Data(repeating: 7, count: 32)
        TrustedDeviceStore(url: url).add(DeviceInfo(publicKey: key, name: "iPhone"))
        let reopened = TrustedDeviceStore(url: url)
        #expect(reopened.contains(key))
        #expect(reopened.all.map(\.name) == ["iPhone"])
    }

    @Test func aRemovedDeviceIsNoLongerTrusted() {
        let url = temporaryFile()
        let store = TrustedDeviceStore(url: url)
        let key = Data(repeating: 7, count: 32), other = Data(repeating: 8, count: 32)
        store.add(DeviceInfo(publicKey: key, name: "iPhone")); store.add(DeviceInfo(publicKey: other, name: "MacBook"))
        store.remove(key)
        #expect(!TrustedDeviceStore(url: url).contains(key))
        #expect(TrustedDeviceStore(url: url).contains(other))
    }

    @Test func clearingRemovesEveryDevice() {
        let url = temporaryFile()
        let store = TrustedDeviceStore(url: url)
        store.add(DeviceInfo(publicKey: Data(repeating: 7, count: 32), name: "iPhone"))
        store.removeAll()
        #expect(TrustedDeviceStore(url: url).all.isEmpty)
    }

    @Test func approvingTheSameDeviceAgainOnlyUpdatesItsName() {
        let store = TrustedDeviceStore(url: nil)
        let key = Data(repeating: 7, count: 32)
        store.add(DeviceInfo(publicKey: key, name: "iPhone")); store.add(DeviceInfo(publicKey: key, name: "Yeni ad"))
        #expect(store.all.map(\.name) == ["Yeni ad"])
    }

    @Test func aDeviceNameFromTheNetworkIsCleanedBeforeItIsShown() {
        #expect(DeviceInfo(publicKey: Data(), name: "  iPhone\n\u{07}  ").name == "iPhone")
        #expect(DeviceInfo(publicKey: Data(), name: "").name == "Unnamed device")
        #expect(DeviceInfo(publicKey: Data(), name: String(repeating: "a", count: 500)).name.count == 40)
    }
}

@Suite struct TrustedDeviceListTests {
    private func device(_ byte: UInt8, _ name: String, at time: TimeInterval) -> TrustedDevice {
        TrustedDevice(publicKey: Data(repeating: byte, count: 32), name: name, added: Date(timeIntervalSince1970: time))
    }

    @Test func theCollapsedListShowsOnlyTheNewestDevice() {
        let devices = [device(1, "MacBook", at: 100), device(2, "iPhone", at: 300), device(3, "iPad", at: 200)]
        #expect(devices.shown(expanded: false).map(\.name) == ["iPhone"])
    }

    @Test func theExpandedListShowsEveryDeviceNewestFirst() {
        let devices = [device(1, "MacBook", at: 100), device(2, "iPhone", at: 300), device(3, "iPad", at: 200)]
        #expect(devices.shown(expanded: true).map(\.name) == ["iPhone", "iPad", "MacBook"])
    }
}
