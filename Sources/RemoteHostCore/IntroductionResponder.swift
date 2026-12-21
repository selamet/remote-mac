import Foundation
import RemoteKit

/// A request to connect that waits for the person at the Mac.
public struct IntroductionPrompt: Identifiable, Equatable, Sendable {
    public let id: String
    public let email: String
    public let deviceName: String
    public let deviceKey: Data
    /// True when the device is on the Mac's own account.
    public let own: Bool

    public init(id: String, email: String, deviceName: String, deviceKey: Data, own: Bool) {
        self.id = id
        self.email = email
        self.deviceName = deviceName
        self.deviceKey = deviceKey
        self.own = own
    }
}

/// Listens, while the Mac is signed in, for devices asking through the account service to connect,
/// and answers them. The answer carries the pairing code sealed to the asking device, so the
/// service passes it on unread; the decision is always made at the Mac.
public final class IntroductionResponder: @unchecked Sendable {
    /// The two calls to the account service this needs.
    public struct Service: Sendable {
        public var incoming: @Sendable (_ wait: TimeInterval) async throws -> [ConnectionRequest]
        public var answer: @Sendable (_ id: String, _ sealed: Data?) async throws -> Void

        public init(incoming: @escaping @Sendable (TimeInterval) async throws -> [ConnectionRequest],
                    answer: @escaping @Sendable (String, Data?) async throws -> Void) {
            self.incoming = incoming
            self.answer = answer
        }
    }

    private let service: Service
    private let code: @Sendable () -> PairingCode?
    private let trusted: TrustedDeviceStore
    private let guests: GuestPasses?
    private let wait: TimeInterval
    private let retryDelay: Duration

    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var open: [String: ConnectionRequest] = [:]
    /// Requests already answered here; the service may list one a moment longer.
    private var done: Set<String> = []

    /// A request appeared that the person has to decide on.
    public var onPrompt: (@Sendable (IntroductionPrompt) -> Void)?
    /// A shown request no longer needs an answer: it was answered, withdrawn or ran out.
    public var onClosed: (@Sendable (String) -> Void)?
    /// The account no longer knows this Mac; listening has stopped.
    public var onSignedOut: (@Sendable () -> Void)?

    /// `code` is what an allowed device is given; nil while the Mac cannot be connected to.
    public init(service: Service, code: @escaping @Sendable () -> PairingCode?, trusted: TrustedDeviceStore, guests: GuestPasses? = nil,
                wait: TimeInterval = 20, retryDelay: Duration = .seconds(5)) {
        self.service = service
        self.code = code
        self.trusted = trusted
        self.guests = guests
        self.wait = wait
        self.retryDelay = retryDelay
    }

    public func start() {
        lock.lock()
        defer { lock.unlock() }
        guard task == nil else { return }
        task = Task { [weak self] in await self?.listen() }
    }

    public func stop() {
        lock.lock()
        task?.cancel()
        task = nil
        let ids = Array(open.keys)
        open.removeAll()
        lock.unlock()
        ids.forEach { onClosed?($0) }
    }

    /// The person's decision on a shown request. Allowing trusts the device from now on, unless
    /// `once` is set: then it gets a pass that ends with its session.
    public func answer(_ id: String, allow: Bool, once: Bool = false) async {
        let request: ConnectionRequest? = lock.withLock {
            guard let request = open.removeValue(forKey: id) else { return nil }
            done.insert(id)
            return request
        }
        guard let request else { return }
        await send(request, allow: allow, once: once && guests != nil)
        onClosed?(id)
    }

    private func listen() async {
        while !Task.isCancelled {
            do {
                let requests = try await service.incoming(wait)
                if Task.isCancelled { return }
                await take(requests)
            } catch AccountError.signedOut {
                stop()
                onSignedOut?()
                return
            } catch {
                try? await Task.sleep(for: retryDelay)
            }
        }
    }

    private func take(_ requests: [ConnectionRequest]) async {
        let listed = Set(requests.map(\.id))
        let (gone, fresh): ([String], [ConnectionRequest]) = lock.withLock {
            let gone = open.keys.filter { !listed.contains($0) }
            gone.forEach { open.removeValue(forKey: $0) }
            done.formIntersection(listed)
            return (gone, requests.filter { open[$0.id] == nil && !done.contains($0.id) })
        }
        gone.forEach { onClosed?($0) }
        // Without a code there is nothing to give; the request stays with the service until there is, or it runs out.
        guard code() != nil else { return }
        for request in fresh {
            guard IntroductionOffer.isGenuine(key: request.key, signature: request.signature, deviceKey: request.deviceKey) else {
                lock.withLock { _ = done.insert(request.id) }
                await send(request, allow: false)
                continue
            }
            if trusted.contains(request.deviceKey) {
                lock.withLock { _ = done.insert(request.id) }
                await send(request, allow: true)
                continue
            }
            lock.withLock { open[request.id] = request }
            let device = DeviceInfo(publicKey: request.deviceKey, name: request.deviceName)
            onPrompt?(IntroductionPrompt(id: request.id, email: request.email, deviceName: device.name,
                                         deviceKey: request.deviceKey, own: request.own))
        }
    }

    private func send(_ request: ConnectionRequest, allow: Bool, once: Bool = false) async {
        var sealed: Data?
        if allow, let code = code() {
            sealed = try? IntroductionGrant(code: code, once: once).sealed(to: request.key)
        }
        if sealed != nil {
            if once {
                guests?.grant(request.deviceKey)
            } else {
                trusted.add(DeviceInfo(publicKey: request.deviceKey, name: request.deviceName))
            }
        }
        // If this fails the asker sees the request run out and asks again.
        try? await service.answer(request.id, sealed)
    }
}
