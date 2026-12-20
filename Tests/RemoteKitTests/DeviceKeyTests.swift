import Foundation
import Testing
import RemoteKit

@Suite struct DeviceKeyTests {
    private let keys = SessionKeys(shared: try! SharedKey(raw: Data(repeating: 3, count: 32)),
                                   clientNonce: Data(repeating: 1, count: 32), hostNonce: Data(repeating: 2, count: 32))

    @Test func aSignatureVerifiesWithTheDevicesPublicKey() {
        let device = DeviceKey()
        let transcript = keys.deviceTranscript(publicKey: device.publicKey, name: "iPhone")
        #expect(DeviceKey.verify(signature: device.sign(transcript), transcript: transcript, publicKey: device.publicKey))
    }

    @Test func aSignatureFromAnotherDeviceDoesNotVerify() {
        let device = DeviceKey(), impostor = DeviceKey()
        let transcript = keys.deviceTranscript(publicKey: device.publicKey, name: "iPhone")
        #expect(!DeviceKey.verify(signature: impostor.sign(transcript), transcript: transcript, publicKey: device.publicKey))
    }

    @Test func aSignatureFromAnotherSessionDoesNotVerify() {
        let device = DeviceKey()
        let other = SessionKeys(shared: try! SharedKey(raw: Data(repeating: 3, count: 32)),
                                clientNonce: Data(repeating: 1, count: 32), hostNonce: Data(repeating: 9, count: 32))
        let replayed = device.sign(other.deviceTranscript(publicKey: device.publicKey, name: "iPhone"))
        #expect(!DeviceKey.verify(signature: replayed, transcript: keys.deviceTranscript(publicKey: device.publicKey, name: "iPhone"),
                                  publicKey: device.publicKey))
    }

    @Test func garbageNeverVerifies() {
        #expect(!DeviceKey.verify(signature: Data(repeating: 0, count: 64), transcript: Data([1]), publicKey: Data(repeating: 0, count: 5)))
    }

    @Test func theKeySurvivesBeingStoredAndLoaded() throws {
        let device = DeviceKey()
        #expect(try DeviceKey(raw: device.raw).publicKey == device.publicKey)
        #expect(device.publicKey.count == 32)
    }

    @Test func bothSidesDeriveTheSameFourDigitApprovalCode() {
        let device = DeviceKey()
        let hostSide = SessionKeys(shared: try! SharedKey(raw: Data(repeating: 3, count: 32)),
                                   clientNonce: Data(repeating: 1, count: 32), hostNonce: Data(repeating: 2, count: 32))
        let code = keys.approvalCode(devicePublicKey: device.publicKey)
        #expect(code == hostSide.approvalCode(devicePublicKey: device.publicKey))
        #expect(code.count == 4 && code.allSatisfy(\.isNumber))
    }

    @Test func theDeviceKeyIsKeptInTheKeychain() throws {
        let service = "com.remotemac.tests.device.\(UUID().uuidString)"
        defer { DeviceKeyStore.delete(service: service) }
        let first = try DeviceKeyStore.loadOrCreate(service: service)
        #expect(try DeviceKeyStore.loadOrCreate(service: service).publicKey == first.publicKey)
    }
}
