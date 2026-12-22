import SwiftUI
import RemoteKit

/// The dark card with the scannable code: what the Mac shows to be paired with.
public struct PairingCard: View {
    private let code: String
    private let name: String
    private let address: String?
    private let connected: Bool
    private let qrSide: CGFloat

    public init(code: String, name: String, address: String?, connected: Bool, qrSide: CGFloat = 260) {
        self.code = code
        self.name = name
        self.address = address
        self.connected = connected
        self.qrSide = qrSide
    }

    public var body: some View {
        HeroCard(padding: qrSide * 0.075) {
            VStack(spacing: qrSide * 0.06) {
                HStack(spacing: 8) {
                    LogoMark(ticks: Theme.lemon, pill: .white).frame(width: 24, height: 24)
                    Text("REMOTE MAC").font(Theme.display(10, .semibold)).tracking(1.8).foregroundStyle(.white.opacity(0.75))
                    Spacer(minLength: 8)
                    HStack(spacing: 7) {
                        PulsingDot(color: connected ? Theme.teal : Theme.lemon, pulsing: !connected)
                        Text(connected ? L("Connected") : L("Waiting")).font(Theme.font(12, .semibold)).foregroundStyle(.white)
                    }
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(.white.opacity(0.10), in: Capsule())
                }
                StyledQRCode(code)
                    .frame(width: qrSide, height: qrSide)
                    .overlay(ViewfinderCorners().stroke(Theme.lemon, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)).padding(-qrSide * 0.035))
                    .padding(qrSide * 0.035)
                VStack(spacing: 3) {
                    Text(name).font(Theme.mono(13, .semibold)).foregroundStyle(.white).lineLimit(1).truncationMode(.middle)
                    if let address {
                        Text(address).font(Theme.mono(11)).foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Viewfinder corners around a code, on the Mac's card and in the phone's scanner.
public struct ViewfinderCorners: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        let arm = min(rect.width, rect.height) * 0.11, r = arm * 0.55
        var p = Path()
        for (corner, sx, sy) in [(CGPoint(x: rect.minX, y: rect.minY), 1.0, 1.0), (CGPoint(x: rect.maxX, y: rect.minY), -1.0, 1.0),
                                 (CGPoint(x: rect.maxX, y: rect.maxY), -1.0, -1.0), (CGPoint(x: rect.minX, y: rect.maxY), 1.0, -1.0)] {
            p.move(to: CGPoint(x: corner.x, y: corner.y + sy * arm))
            p.addLine(to: CGPoint(x: corner.x, y: corner.y + sy * r))
            p.addQuadCurve(to: CGPoint(x: corner.x + sx * r, y: corner.y), control: corner)
            p.addLine(to: CGPoint(x: corner.x + sx * arm, y: corner.y))
        }
        return p
    }
}
