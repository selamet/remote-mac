import Darwin
import Foundation

public enum ControlClientError: Error, Equatable {
    /// Nothing is listening: the app is not running, or is a version without the control socket.
    case notRunning
    /// The app closed the connection.
    case closed
    case badReply
}

/// The command's end of the control socket. Blocking reads and writes: the command does one thing at a time.
public final class ControlClient {
    public let fileDescriptor: Int32
    private var buffer = Data()

    public init(path: String = ControlSocket.defaultPath) throws {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw ControlClientError.notRunning }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlClientError.notRunning }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            close(fd)
            throw ControlClientError.notRunning
        }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        fileDescriptor = fd
    }

    deinit { close(fileDescriptor) }

    /// Sends a request and waits for its reply.
    public func send(_ request: ControlRequest) throws -> ControlReply {
        try write(request)
        return try readReply()
    }

    public func write(_ request: ControlRequest) throws {
        try writeRaw(try ControlCodec.encode(request))
    }

    func writeRaw(_ data: Data) throws {
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fileDescriptor, raw.baseAddress! + offset, raw.count - offset)
                guard n > 0 else { throw ControlClientError.closed }
                offset += n
            }
        }
    }

    /// The next reply line, waiting for it if it has not arrived.
    public func readReply() throws -> ControlReply {
        while true {
            if let reply = try takeReply() { return reply }
            try fill()
        }
    }

    /// A reply already read from the socket, if a whole line is there. For callers that poll the descriptor.
    public func takeReply() throws -> ControlReply? {
        guard let end = buffer.firstIndex(of: 0x0A) else { return nil }
        let line = buffer[buffer.startIndex..<end]
        buffer.removeSubrange(buffer.startIndex...end)
        guard let reply = try? ControlCodec.decode(ControlReply.self, from: Data(line)) else { throw ControlClientError.badReply }
        return reply
    }

    /// Reads what is waiting on the socket into the buffer; throws once the app has closed it.
    public func fill() throws {
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        let count = Darwin.read(fileDescriptor, &chunk, chunk.count)
        guard count > 0 else { throw ControlClientError.closed }
        buffer.append(contentsOf: chunk[0..<count])
    }
}
