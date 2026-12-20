import Foundation

public let protocolVersion: UInt16 = 2

/// Why a session ended; carried by `ControlMessage.bye`.
public enum ByeReason: UInt8, Sendable {
    case userQuit = 0, busy = 1, captureStopped = 2, authFailed = 3, protocolError = 4
    /// The person at the Mac said no, or nobody answered in time.
    case denied = 5, approvalExpired = 6
}

/// Messages on the reliable control channel. The first byte is the message type.
public enum ControlMessage: Equatable, Sendable {
    /// The most one `text` message carries.
    public static let maxTextBytes = 4096
    /// The most an app list may weigh on the wire.
    public static let maxAppListBytes = 600_000

    case hello(version: UInt16, clientNonce: Data)
    case helloAck(hostNonce: Data, proof: Data)
    case clientProof(Data)
    /// The device's public signing key, its name, and a signature over this session's transcript.
    case identify(publicKey: Data, name: String, signature: Data)
    /// The host is asking the person at the Mac whether this new device may connect.
    case approvalPending
    /// The device is in; the session starts.
    case welcome
    case configure(width: UInt16, height: UInt16, fps: UInt8)
    case streamInfo(width: UInt16, height: UInt16, displayWidth: UInt16, displayHeight: UInt16)
    case requestKeyframe
    /// The Mac's displays and the one being shown. Host to client.
    case displays([DisplayInfo], selected: UInt32)
    /// The display the client wants to see.
    case selectDisplay(UInt32)
    /// Whether the Mac's own screens should be blacked out while it is controlled.
    case curtain(enabled: Bool)
    /// Whether the client wants the Mac's sound.
    case audio(enabled: Bool)
    /// What the client wants the stream to favour from now on.
    case quality(StreamQuality)
    /// macOS virtual key code and the low 32 bits of `CGEventFlags`.
    case key(code: UInt16, down: Bool, flags: UInt32)
    /// Text to type as it is, whatever keyboard layout the Mac uses.
    case text(String)
    /// The client wants to know which apps are open on the Mac.
    case requestApps
    /// The Mac's open apps. Host to client.
    case apps([AppInfo])
    /// Bring this app to the front.
    case activateApp(pid: UInt32)
    /// A trackpad gesture's effect, asked for by name.
    case systemAction(SystemAction)
    /// Sent by the Mac after a click: whether keyboard focus is now on a place to type.
    case textFocus(Bool)
    /// Pointer position is normalized 0…65535 across the streamed picture.
    case button(index: UInt8, down: Bool, x: UInt16, y: UInt16, clicks: UInt8)
    /// Nanoseconds on the client's monotonic clock.
    /// Text copied on one side, to be put on the other side's clipboard.
    case clipboard(String)
    case ping(clientTime: UInt64)
    case pong(clientTime: UInt64, hostTime: UInt64)
    /// A long, heavy job on the Mac has just finished; it took this long.
    case workFinished(seconds: UInt32)
    /// Sent by the Mac every few seconds during a session.
    case hostStatus(HostStatus)
    case bye(ByeReason)

    public func encoded() -> Data {
        var w = ByteWriter()
        switch self {
        case let .hello(version, clientNonce):
            w.u8(0x01); w.u16(version); w.lengthPrefixed(clientNonce)
        case let .helloAck(hostNonce, proof):
            w.u8(0x02); w.lengthPrefixed(hostNonce); w.lengthPrefixed(proof)
        case let .clientProof(proof):
            w.u8(0x03); w.lengthPrefixed(proof)
        case let .identify(publicKey, name, signature):
            w.u8(0x04); w.lengthPrefixed(publicKey); w.lengthPrefixed(Data(name.utf8.prefix(256))); w.lengthPrefixed(signature)
        case .approvalPending:
            w.u8(0x05)
        case .welcome:
            w.u8(0x06)
        case let .configure(width, height, fps):
            w.u8(0x10); w.u16(width); w.u16(height); w.u8(fps)
        case let .streamInfo(width, height, displayWidth, displayHeight):
            w.u8(0x11); w.u16(width); w.u16(height); w.u16(displayWidth); w.u16(displayHeight)
        case .requestKeyframe:
            w.u8(0x12)
        case let .quality(quality):
            w.u8(0x13); w.u8(quality.rawValue)
        case let .audio(enabled):
            w.u8(0x14); w.u8(enabled ? 1 : 0)
        case let .displays(list, selected):
            w.u8(0x15); w.u32(selected); w.u8(UInt8(clamping: list.count))
            for display in list.prefix(255) {
                w.u32(display.id); w.u16(display.width); w.u16(display.height); w.u8(display.isMain ? 1 : 0)
                w.lengthPrefixed(Data(display.name.utf8))
            }
        case let .selectDisplay(id):
            w.u8(0x16); w.u32(id)
        case let .curtain(enabled):
            w.u8(0x17); w.u8(enabled ? 1 : 0)
        case let .key(code, down, flags):
            w.u8(0x20); w.u16(code); w.u8(down ? 1 : 0); w.u32(flags)
        case let .text(text):
            w.u8(0x22); w.bytes(Data(text.utf8.prefix(ControlMessage.maxTextBytes)))
        case let .textFocus(onText):
            w.u8(0x23); w.u8(onText ? 1 : 0)
        case let .systemAction(action):
            w.u8(0x24); w.u8(action.rawValue)
        case .requestApps:
            w.u8(0x25)
        case let .apps(list):
            let shown = list.prefix(255)
            w.u8(0x26); w.u8(UInt8(shown.count))
            // Names always fit; icons are sent while the message stays comfortably under the frame limit.
            var budget = ControlMessage.maxAppListBytes - shown.count * 200
            for app in shown {
                let icon = app.icon.count <= budget ? app.icon : Data()
                budget -= icon.count
                w.u32(app.pid); w.u8(app.isActive ? 1 : 0)
                w.lengthPrefixed(Data(app.name.utf8)); w.lengthPrefixed(icon)
            }
        case let .activateApp(pid):
            w.u8(0x27); w.u32(pid)
        case let .button(index, down, x, y, clicks):
            w.u8(0x21); w.u8(index); w.u8(down ? 1 : 0); w.u16(x); w.u16(y); w.u8(clicks)
        case let .clipboard(text):
            w.u8(0x40); w.bytes(Data(text.utf8))
        case let .ping(clientTime):
            w.u8(0x30); w.u64(clientTime)
        case let .pong(clientTime, hostTime):
            w.u8(0x31); w.u64(clientTime); w.u64(hostTime)
        case let .workFinished(seconds):
            w.u8(0x33); w.u32(seconds)
        case let .hostStatus(status):
            w.u8(0x32); w.u8(status.cpu); w.u8(status.memory); w.u8(status.thermal)
        case let .bye(reason):
            w.u8(0x3F); w.u8(reason.rawValue)
        }
        return w.data
    }

    public init(decoding data: Data) throws {
        var r = ByteReader(data)
        switch try r.u8() {
        case 0x01: self = .hello(version: try r.u16(), clientNonce: try r.lengthPrefixed())
        case 0x02: self = .helloAck(hostNonce: try r.lengthPrefixed(), proof: try r.lengthPrefixed())
        case 0x03: self = .clientProof(try r.lengthPrefixed())
        case 0x04:
            let publicKey = try r.lengthPrefixed()
            guard let name = String(data: try r.lengthPrefixed(), encoding: .utf8) else { throw WireError.invalid("name") }
            self = .identify(publicKey: publicKey, name: name, signature: try r.lengthPrefixed())
        case 0x05: self = .approvalPending
        case 0x06: self = .welcome
        case 0x10: self = .configure(width: try r.u16(), height: try r.u16(), fps: try r.u8())
        case 0x11:
            self = .streamInfo(width: try r.u16(), height: try r.u16(), displayWidth: try r.u16(), displayHeight: try r.u16())
        case 0x12: self = .requestKeyframe
        case 0x20: self = .key(code: try r.u16(), down: try r.u8() != 0, flags: try r.u32())
        case 0x21:
            self = .button(index: try r.u8(), down: try r.u8() != 0, x: try r.u16(), y: try r.u16(), clicks: try r.u8())
        case 0x22:
            let body = r.rest()
            guard body.count <= ControlMessage.maxTextBytes, let text = String(data: body, encoding: .utf8) else { throw WireError.invalid("text") }
            self = .text(text)
        case 0x13:
            guard let quality = StreamQuality(rawValue: try r.u8()) else { throw WireError.invalid("quality") }
            self = .quality(quality)
        case 0x14: self = .audio(enabled: try r.u8() != 0)
        case 0x15:
            let selected = try r.u32()
            var list: [DisplayInfo] = []
            for _ in 0..<Int(try r.u8()) {
                let id = try r.u32(), width = try r.u16(), height = try r.u16(), isMain = try r.u8() != 0
                guard let name = String(data: try r.lengthPrefixed(), encoding: .utf8) else { throw WireError.invalid("display name") }
                list.append(DisplayInfo(id: id, name: name, width: width, height: height, isMain: isMain))
            }
            self = .displays(list, selected: selected)
        case 0x16: self = .selectDisplay(try r.u32())
        case 0x17: self = .curtain(enabled: try r.u8() != 0)
        case 0x23: self = .textFocus(try r.u8() != 0)
        case 0x24:
            guard let action = SystemAction(rawValue: try r.u8()) else { throw WireError.invalid("action") }
            self = .systemAction(action)
        case 0x25: self = .requestApps
        case 0x26:
            var list: [AppInfo] = []
            for _ in 0..<Int(try r.u8()) {
                let pid = try r.u32(), active = try r.u8() != 0
                guard let name = String(data: try r.lengthPrefixed(), encoding: .utf8) else { throw WireError.invalid("app name") }
                list.append(AppInfo(pid: pid, name: name, icon: try r.lengthPrefixed(), isActive: active))
            }
            self = .apps(list)
        case 0x27: self = .activateApp(pid: try r.u32())
        case 0x32: self = .hostStatus(HostStatus(cpu: try r.u8(), memory: try r.u8(), thermal: try r.u8()))
        case 0x33: self = .workFinished(seconds: try r.u32())
        case 0x40:
            let body = r.rest()
            guard body.count <= ClipboardSync.maxBytes, let text = String(data: body, encoding: .utf8) else { throw WireError.invalid("clipboard") }
            self = .clipboard(text)
        case 0x30: self = .ping(clientTime: try r.u64())
        case 0x31: self = .pong(clientTime: try r.u64(), hostTime: try r.u64())
        case 0x3F:
            guard let reason = ByeReason(rawValue: try r.u8()) else { throw WireError.invalid("reason") }
            self = .bye(reason)
        default: throw WireError.invalid("type")
        }
    }
}
