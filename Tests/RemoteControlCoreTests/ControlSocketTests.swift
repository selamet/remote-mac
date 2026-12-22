import Foundation
import Testing
@testable import RemoteControlCore

private func snapshot(sharing: Bool = true, pending: [HostSnapshot.Pending] = []) -> HostSnapshot {
    HostSnapshot(version: "1.2.3", sharing: sharing, screenRecording: true, accessibility: true, listening: sharing,
                 name: "mini.local", address: "192.168.1.20", link: "remotemac://pair?n=mini.local&k=ABCD",
                 pending: pending)
}

/// A socket path short enough for `sun_path`, in a folder of its own.
private func socketPath() -> String {
    let folder = URL(fileURLWithPath: "/tmp").appendingPathComponent("rmc-\(UUID().uuidString.prefix(8))")
    return folder.appendingPathComponent("control.sock").path
}

/// Records what the server was asked and answers from a state it changes.
private final class FakeApp: @unchecked Sendable {
    private let lock = NSLock()
    private var state = snapshot(sharing: false)
    private(set) var asked: [ControlRequest] = []

    func handle(_ request: ControlRequest) -> ControlReply {
        lock.withLock {
            asked.append(request)
            switch request.command {
            case .start: state.sharing = true
            case .stop: state.sharing = false
            case .forget where request.argument == "nobody": return ControlReply(ok: false, error: "No such device", status: state)
            default: break
            }
            return ControlReply(status: state)
        }
    }
}

@Suite(.serialized) struct ControlSocketTests {
    @Test func aRequestAndItsReplySurviveTheWire() throws {
        let request = ControlRequest(.allow, argument: "abc")
        let line = try ControlCodec.encode(request)
        #expect(line.last == 0x0A)
        #expect(try ControlCodec.decode(ControlRequest.self, from: line.dropLast()) == request)
        let reply = ControlReply(status: snapshot(pending: [.init(id: "1", device: "iPad", code: "0421")]))
        #expect(try ControlCodec.decode(ControlReply.self, from: try ControlCodec.encode(reply).dropLast()) == reply)
        #expect(String(decoding: try ControlCodec.encode(ControlRequest(.newKey)), as: UTF8.self).contains("\"new-key\""))
    }

    @Test func theCommandIsAnsweredOverTheSocket() async throws {
        let app = FakeApp()
        let path = socketPath()
        let server = ControlServer(path: path) { app.handle($0) }
        try server.start()
        defer { server.stop() }

        let client = try ControlClient(path: path)
        let reply = try client.send(ControlRequest(.start))
        #expect(reply.ok)
        #expect(reply.status.sharing)
        let refused = try client.send(ControlRequest(.forget, argument: "nobody"))
        #expect(!refused.ok)
        #expect(refused.error == "No such device")
        #expect(app.asked.map(\.command) == [.start, .forget])
    }

    @Test func onlyThisUserCanOpenTheSocket() throws {
        let path = socketPath()
        let server = ControlServer(path: path) { ControlReply(status: snapshot(sharing: $0.command == .start)) }
        try server.start()
        defer { server.stop() }
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let folder = try FileManager.default.attributesOfItem(atPath: (path as NSString).deletingLastPathComponent)[.posixPermissions] as? Int
        #expect(folder == 0o700)
    }

    @Test func aSocketLeftByACrashedAppIsReplaced() throws {
        let path = socketPath()
        let first = ControlServer(path: path) { ControlReply(status: snapshot(sharing: $0.command == .start)) }
        try first.start()
        first.abandon()
        let second = ControlServer(path: path) { _ in ControlReply(status: snapshot()) }
        try second.start()
        defer { second.stop() }
        #expect(try ControlClient(path: path).send(ControlRequest(.status)).status.sharing)
    }

    @Test func withoutTheAppTheCommandIsToldItIsNotRunning() {
        #expect(throws: ControlClientError.notRunning) { try ControlClient(path: socketPath()) }
    }

    @Test func aWatcherHearsEveryChange() async throws {
        let path = socketPath()
        let server = ControlServer(path: path) { _ in ControlReply(status: snapshot(sharing: false)) }
        try server.start()
        defer { server.stop() }

        let watcher = try ControlClient(path: path)
        try watcher.write(ControlRequest(.watch))
        #expect(try watcher.readReply().status.sharing == false)
        server.publish(snapshot(sharing: true, pending: [.init(id: "7", device: "iPhone", code: "1234")]))
        let next = try watcher.readReply()
        #expect(next.status.sharing)
        #expect(next.status.pending.first?.code == "1234")
    }

    @Test func aLineThatIsNotARequestIsRefusedWithoutClosingTheConnection() throws {
        let path = socketPath()
        let server = ControlServer(path: path) { _ in ControlReply(status: snapshot()) }
        try server.start()
        defer { server.stop() }
        let client = try ControlClient(path: path)
        try client.writeRaw(Data("hello\n".utf8))
        let refused = try client.readReply()
        #expect(!refused.ok)
        #expect(try client.send(ControlRequest(.status)).ok)
    }
}
