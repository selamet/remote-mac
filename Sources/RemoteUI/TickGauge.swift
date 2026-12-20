import SwiftUI

public enum GaugeMath {
    /// How far `value` is toward `target`, from 0 to 1.
    public static func progress(value: Double, target: Double) -> Double {
        guard target > 0, value.isFinite, target.isFinite else { return 0 }
        return min(max(value / target, 0), 1)
    }

    public static func litTicks(progress: Double, total: Int) -> Int {
        min(max(Int((progress * Double(total)).rounded()), 0), total)
    }
}

/// The outline of a stadium (a pill), starting at the middle of the left end and going clockwise over the top.
struct StadiumOutline: Shape {
    func path(in rect: CGRect) -> Path {
        let r = min(rect.height, rect.width) / 2
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.midY), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.midY), radius: r, startAngle: .degrees(270), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.midY), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        return p
    }
}

/// The ticked oval gauge: ticks light up clockwise as `progress` goes from 0 to 1.
public struct TickGauge<Label: View>: View {
    private let progress: Double
    private let thickness: CGFloat
    private let track: Color
    private let label: Label

    /// `track` is the color of the unlit ticks; pass a light one on a dark card.
    public init(progress: Double, thickness: CGFloat = 14, track: Color = Theme.ink.opacity(0.13), @ViewBuilder label: () -> Label) {
        self.track = track
        self.progress = min(max(progress, 0), 1)
        self.thickness = thickness
        self.label = label()
    }

    public var body: some View {
        let style = StrokeStyle(lineWidth: thickness, dash: [thickness * 0.18, thickness * 0.24])
        ZStack {
            StadiumOutline().stroke(track, style: style)
            StadiumOutline().trim(from: 0, to: progress).stroke(Theme.teal, style: style)
            label
        }
        .padding(thickness / 2)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text("\(Int(progress * 100))%"))
    }
}

/// The app's mark: a ticked stadium with a pill in the middle. `solid` is the single-color
/// version for small sizes such as the menu bar.
public struct LogoMark: View {
    private let reveal: Double
    private let solid: Bool
    private let ticks: Color
    private let pill: Color

    /// `reveal` draws the ticks from none (0) to all (1), for the launch animation.
    public init(solid: Bool = false, ticks: Color = Theme.teal, pill: Color = Theme.ink, reveal: Double = 1) {
        self.reveal = min(max(reveal, 0), 1)
        self.solid = solid
        self.ticks = ticks
        self.pill = pill
    }

    public var body: some View {
        GeometryReader { proxy in
            let u = min(proxy.size.width, proxy.size.height) / 100
            ZStack {
                if solid {
                    StadiumOutline().stroke(ticks, lineWidth: 9 * u).frame(width: 76 * u, height: 44 * u)
                } else {
                    StadiumOutline().trim(from: 0, to: reveal).stroke(ticks, style: StrokeStyle(lineWidth: 13 * u, dash: [2.3 * u, 3.1 * u]))
                        .frame(width: 78 * u, height: 46 * u)
                }
                Capsule().fill(pill).frame(width: 26 * u * min(reveal * 2, 1), height: 14 * u)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// A drawn badge for a step: a black disc with a symbol, inside a ring of ticks.
public struct StepBadge: View {
    private let symbol: String

    /// `symbol` is an SF Symbol name.
    public init(symbol: String) { self.symbol = symbol }

    public var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                Circle().stroke(Theme.teal, style: StrokeStyle(lineWidth: side * 0.09, dash: [side * 0.018, side * 0.026]))
                    .padding(side * 0.045)
                Circle().fill(Theme.ink).padding(side * 0.17)
                Image(systemName: symbol)
                    .font(.system(size: side * 0.3, weight: .medium))
                    .foregroundStyle(Theme.lemon)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
