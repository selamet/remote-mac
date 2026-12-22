import SwiftUI
import RemoteKit

/// The dark card while a device is controlling this Mac: who it is and for how long. It takes
/// the pairing card's place, since a code nobody needs to scan says nothing.
public struct SessionCard: View {
    private let device: String
    private let since: Date
    private let name: String
    private let address: String?
    private let side: CGFloat

    public init(device: String, since: Date, name: String, address: String?, side: CGFloat = 260) {
        self.device = device
        self.since = since
        self.name = name
        self.address = address
        self.side = side
    }

    /// A drawn glyph for the kind of device, guessed from what it calls itself.
    public static func symbol(for device: String) -> String {
        let lowered = device.lowercased()
        if lowered.contains("ipad") { return "ipad" }
        if lowered.contains("mac") { return "laptopcomputer" }
        return "iphone"
    }

    public var body: some View {
        HeroCard(padding: side * 0.075) {
            VStack(spacing: side * 0.07) {
                HStack(spacing: 8) {
                    LogoMark(ticks: Theme.lemon, pill: .white).frame(width: 24, height: 24)
                    Text("REMOTE MAC").font(Theme.display(10, .semibold)).tracking(1.8).foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1).fixedSize()
                    Spacer(minLength: 8)
                    HStack(spacing: 7) {
                        PulsingDot(color: Theme.teal, pulsing: true)
                        Text(L("Connected")).font(Theme.font(12, .semibold)).foregroundStyle(.white)
                    }
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(.white.opacity(0.10), in: Capsule())
                }
                TickGauge(progress: 1, thickness: side * 0.07, track: .white.opacity(0.12)) {
                    Image(systemName: Self.symbol(for: device))
                        .font(.system(size: side * 0.2, weight: .regular))
                        .foregroundStyle(Theme.lemon)
                }
                .frame(width: side * 0.8, height: side * 0.5)
                VStack(spacing: 5) {
                    Text(device).font(Theme.display(side * 0.085, .bold)).tracking(-0.4).foregroundStyle(.white)
                        .lineLimit(1).truncationMode(.tail)
                    Text(L("is using this Mac")).font(Theme.font(13)).foregroundStyle(.white.opacity(0.6))
                }
                HStack(spacing: 7) {
                    Image(systemName: "clock").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.lemon)
                    Text(since, style: .timer).font(Theme.mono(13, .semibold)).foregroundStyle(.white).monospacedDigit()
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.white.opacity(0.10), in: Capsule())
                VStack(spacing: 3) {
                    Text(name).font(Theme.mono(12, .semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).truncationMode(.middle)
                    if let address {
                        Text(address).font(Theme.mono(11)).foregroundStyle(.white.opacity(0.45))
                    }
                }
            }
            .frame(width: side * 1.07)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}
