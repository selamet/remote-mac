import Foundation

/// The newest Mac build, as the site announces it in `version.json`.
public struct Release: Codable, Equatable, Sendable {
    public var version: String
    /// The notarized disk image of that version.
    public var url: String
    public var sha256: String

    public init(version: String, url: String, sha256: String) {
        self.version = version
        self.url = url
        self.sha256 = sha256
    }

    public static let manifestURL = URL(string: "https://remotemac.selamet.dev/version.json")!

    /// Whether this release is newer than the version installed; `nil` means the installed one is unknown.
    public func isUpdate(for installed: String?) -> Bool {
        installed.map { Self.isVersion(version, newerThan: $0) } ?? false
    }

    /// `0.10.0` is newer than `0.9.9`; missing parts count as zero, so `1.0` equals `1.0.0`. Text that is not a
    /// version is never newer.
    public static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        func parts(_ text: String) -> [Int]? {
            let pieces = text.split(separator: ".").map { Int($0) }
            return pieces.isEmpty || pieces.contains(nil) ? nil : pieces.compactMap { $0 }
        }
        guard let new = parts(candidate), let old = parts(current) else { return false }
        for index in 0..<max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0, b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    /// Asks the site for the newest release, skipping caches on the way.
    public static func latest(timeout: TimeInterval = 10) async throws -> Release {
        var request = URLRequest(url: manifestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Release.self, from: data)
    }
}
