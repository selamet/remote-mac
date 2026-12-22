import AppKit
import Combine
import Foundation
import RemoteControlCore
import RemoteKit
import RemoteUI
import SwiftUI

/// Looks on the site for a newer version when the app starts and once a day after, so the window and the
/// `remote-mac` command can say so. It only reads `version.json`; installing stays with the person.
@MainActor
final class AppUpdates: ObservableObject {
    static let shared = AppUpdates()

    /// The newer release, while there is one.
    @Published private(set) var available: Release?
    /// The version whose notice was closed; it stays closed until an even newer one comes.
    @Published private var dismissed = UserDefaults.standard.string(forKey: "update.dismissed")

    let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private var timer: Timer?

    /// The release to show in the window: there is one, and it was not put away.
    var notice: Release? { available.flatMap { $0.version == dismissed ? nil : $0 } }

    func start() {
        guard timer == nil, !Demo.on else { return }
        Task { await check() }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            Task { await self?.check() }
        }
    }

    func check() async {
        guard let release = try? await Release.latest() else { return }
        available = release.isUpdate(for: current) ? release : nil
    }

    func download() {
        if let release = available, let url = URL(string: release.url) { NSWorkspace.shared.open(url) }
    }

    func dismiss() {
        dismissed = available?.version
        UserDefaults.standard.set(dismissed, forKey: "update.dismissed")
    }
}

/// A slim bar at the bottom of the window while a newer version is out.
struct UpdateNotice: View {
    @ObservedObject private var updates = AppUpdates.shared

    var body: some View {
        if let release = updates.notice {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 18)).foregroundStyle(Theme.teal)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Remote Mac \(release.version) is available")).font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                    Text(L("Download it, or run remote-mac update in a terminal")).font(Theme.font(12)).foregroundStyle(Theme.muted)
                }
                Button(L("Download")) { updates.download() }
                    .buttonStyle(.plain)
                    .font(Theme.font(12, .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Theme.ink, in: Capsule())
                Button { updates.dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.muted)
                        .frame(width: 24, height: 24).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L("Not now"))
            }
            .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 10)
            .background(Color.white.opacity(0.92), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.ink.opacity(0.08), lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
