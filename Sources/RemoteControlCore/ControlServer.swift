import Darwin
import Foundation

public enum ControlServerError: Error, Equatable {
    case pathTooLong
    case socket(String)
}

/// The app's end of the control socket. Listens on a Unix socket only its own user can open, answers each
/// request line with one reply line, and keeps watchers up to date with `publish`.
public final class ControlServer: @unchecked Sendable {
    public typealias Handler = @Sendable (ControlRequest) async -> ControlReply

    private let path: String
    private let handler: Handler
    private let queue = DispatchQueue(label: "remote-mac.control-server")
    private var listener: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var connections: [Int32: Connection] = [:]

    /// Lines longer than this are not requests; the connection is closed.
    private static let maxLine = 64 * 1024

    public init(path: String = ControlSocket.defaultPath, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    public func start() throws {
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        chmod(folder, 0o700)
        // A socket file outlives a crashed app; nothing can be listening on it any more.
        unlink(path)

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw ControlServerError.pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlServerError.socket(String(cString: strerror(errno))) }
        // Nobody else may connect even for the moment between bind and chmod.
        let previous = umask(0o177)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(previous)
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            let reason = String(cString: strerror(errno))
            close(fd)
            throw ControlServerError.socket(reason)
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listener = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptAll() }
        source.resume()
        acceptSource = source
    }

    /// Closes every connection and removes the socket file.
    public func stop() {
        queue.sync {
            closeEverything()
            unlink(path)
        }
    }

    /// Stops listening but leaves the socket file behind, as a crash would. For tests.
    func abandon() {
        queue.sync { closeEverything() }
    }

    /// Sends the state to every connection that asked to watch.
    public func publish(_ status: HostSnapshot) {
        guard let line = try? ControlCodec.encode(ControlReply(status: status)) else { return }
        queue.async {
            for connection in self.connections.values where connection.watching { self.send(line, to: connection) }
        }
    }

    // MARK: - On the queue

    private func closeEverything() {
        acceptSource?.cancel()
        acceptSource = nil
        if listener >= 0 { close(listener) }
        listener = -1
        for connection in connections.values { connection.source.cancel() }
        connections.removeAll()
    }

    private func acceptAll() {
        while true {
            let fd = accept(listener, nil, nil)
            guard fd >= 0 else { return }
            // The file's permissions already keep other users out; this checks again on the connection itself.
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { close(fd); continue }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            let connection = Connection(fd: fd, source: source)
            source.setEventHandler { [weak self, weak connection] in
                guard let self, let connection else { return }
                self.read(connection)
            }
            source.setCancelHandler { close(fd) }
            connections[fd] = connection
            source.resume()
        }
    }

    private func read(_ connection: Connection) {
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        let count = Darwin.read(connection.fd, &chunk, chunk.count)
        guard count > 0 else { return drop(connection) }
        connection.buffer.append(contentsOf: chunk[0..<count])
        while let end = connection.buffer.firstIndex(of: 0x0A) {
            let line = connection.buffer[connection.buffer.startIndex..<end]
            connection.buffer.removeSubrange(connection.buffer.startIndex...end)
            answer(Data(line), on: connection)
        }
        if connection.buffer.count > Self.maxLine { drop(connection) }
    }

    private func answer(_ line: Data, on connection: Connection) {
        let request = try? ControlCodec.decode(ControlRequest.self, from: line)
        let handler = handler
        Task {
            var reply = await handler(request ?? ControlRequest(.status))
            if request == nil {
                reply.ok = false
                reply.error = "Not a request this version understands"
            }
            guard let encoded = try? ControlCodec.encode(reply) else { return }
            self.queue.async {
                guard self.connections[connection.fd] === connection else { return }
                if request?.command == .watch { connection.watching = true }
                self.send(encoded, to: connection)
            }
        }
    }

    private func send(_ line: Data, to connection: Connection) {
        let written = line.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let n = write(connection.fd, raw.baseAddress! + offset, raw.count - offset)
                if n > 0 { offset += n; continue }
                if n < 0 && errno == EAGAIN { usleep(1000); continue }
                return false
            }
            return true
        }
        if !written { drop(connection) }
    }

    private func drop(_ connection: Connection) {
        guard connections.removeValue(forKey: connection.fd) != nil else { return }
        connection.source.cancel()
    }
}

private final class Connection {
    let fd: Int32
    let source: DispatchSourceRead
    var buffer = Data()
    var watching = false

    init(fd: Int32, source: DispatchSourceRead) {
        self.fd = fd
        self.source = source
    }
}
