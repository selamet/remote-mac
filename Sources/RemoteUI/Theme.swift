import SwiftUI

public extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// Colors and type of the "soft" look shared by both apps.
public enum Theme {
    public static let mint = Color(hex: 0xC7E5BB)
    public static let lemon = Color(hex: 0xF4FBCF)
    public static let cream = Color(hex: 0xFBF3EC)
    public static let blush = Color(hex: 0xFDDDD7)
    public static let ink = Color(hex: 0x111111)
    public static let muted = Color(hex: 0x565B50)
    /// Gauge and check marks only.
    public static let teal = Color(hex: 0x399E8E)
    public static let statusYellow = Color(hex: 0xF7FA9E)
    public static let cardRadius: CGFloat = 32

    /// Wide, tight type for headlines and labels.
    public static func display(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font.system(size: size, weight: weight).width(.expanded)
    }

    public static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        Font.system(size: size, weight: weight, design: .monospaced)
    }

    public static let inkSoft = Color(hex: 0x1C211D)

    /// Urbanist when installed, otherwise the system font.
    public static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font.custom("Urbanist", size: size).weight(weight)
    }
}

/// The backdrop of every screen: a soft color field with the logo's ticked ring drifting in it.
public struct SoftBackground: View {
    private let motif: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    /// `motif: false` leaves the rings out, for thin bars.
    public init(motif: Bool = true) { self.motif = motif }

    public var body: some View {
        MeshGradient(width: 3, height: 3, points: [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.45], [0.62, 0.38], [1, 0.55],
            [0, 1], [0.45, 1], [1, 1],
        ], colors: [
            Theme.mint, Theme.lemon, Theme.cream,
            Theme.lemon, Color.white, Theme.blush,
            Theme.cream, Theme.blush, Color(hex: 0xF9C9C0),
        ])
        .overlay {
            if motif {
                GeometryReader { proxy in
                    let side = max(proxy.size.width, proxy.size.height)
                    ZStack {
                        ring(side * 1.05, color: .white.opacity(0.5), width: side * 0.05)
                            .rotationEffect(.degrees(turning ? 360 : 0))
                            .position(x: proxy.size.width * 0.98, y: proxy.size.height * 0.04)
                        ring(side * 0.55, color: Theme.teal.opacity(0.16), width: side * 0.028)
                            .rotationEffect(.degrees(turning ? -360 : 0))
                            .position(x: proxy.size.width * 0.02, y: proxy.size.height * 0.98)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .clipped()
        .ignoresSafeArea()
        .onAppear {
            guard motif, !reduceMotion else { return }
            withAnimation(.linear(duration: 180).repeatForever(autoreverses: false)) { turning = true }
        }
    }

    private func ring(_ diameter: CGFloat, color: Color, width: CGFloat) -> some View {
        Circle()
            .stroke(color, style: StrokeStyle(lineWidth: width, dash: [width * 0.16, width * 0.2]))
            .frame(width: diameter, height: diameter)
    }
}

public struct SoftCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content
    public init(padding: CGFloat = 28, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        content
            .padding(padding)
            .background(
                shape.fill(LinearGradient(colors: [.white.opacity(0.86), .white.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                    .shadow(color: Theme.ink.opacity(0.10), radius: 26, y: 14)
                    .shadow(color: Theme.ink.opacity(0.05), radius: 3, y: 1)
            )
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white, .white.opacity(0.25)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
    }
}

/// The dark card that carries the one thing a screen is about.
public struct HeroCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content
    public init(padding: CGFloat = 20, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 36, style: .continuous)
        content
            .padding(padding)
            .background(
                shape.fill(LinearGradient(colors: [Theme.inkSoft, Theme.ink], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: Theme.ink.opacity(0.30), radius: 30, y: 18)
            )
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

/// A small spaced-out label above a headline.
public struct Eyebrow: View {
    private let text: String
    private let color: Color
    public init(_ text: String, color: Color = Theme.muted) {
        self.text = text
        self.color = color
    }
    public var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(Theme.teal).frame(width: 16, height: 4)
            Text(text.uppercased(with: Locale(identifier: "tr"))).font(Theme.display(10, .semibold)).tracking(1.8).foregroundStyle(color)
        }
        .fixedSize()
    }
}

/// A headline that starts light and lands heavy.
public struct Headline: View {
    private let light: String
    private let bold: String
    private let size: CGFloat
    private let color: Color
    public init(_ light: String, _ bold: String, size: CGFloat = 30, color: Color = Theme.ink) {
        self.light = light
        self.bold = bold
        self.size = size
        self.color = color
    }
    public var body: some View {
        (Text(light).font(Theme.display(size, .light)) + Text(bold).font(Theme.display(size, .bold)))
            .tracking(-size * 0.03)
            .foregroundStyle(color)
            .lineSpacing(-size * 0.08)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A dot that breathes while something is being waited for.
public struct PulsingDot: View {
    private let color: Color
    private let pulsing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var out = false
    public init(color: Color, pulsing: Bool = true) {
        self.color = color
        self.pulsing = pulsing
    }
    public var body: some View {
        Circle().fill(color).frame(width: 8, height: 8)
            .background(Circle().stroke(color.opacity(out ? 0 : 0.7), lineWidth: 2).scaleEffect(out ? 2.8 : 1))
            .onAppear {
                guard pulsing, !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { out = true }
            }
            .accessibilityHidden(true)
    }
}

private struct RiseIn: ViewModifier {
    let delay: Double
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.82).delay(delay)) { shown = true } }
    }
}

public extension View {
    /// Fades and lifts the view into place; stagger siblings with `delay`.
    func riseIn(delay: Double = 0) -> some View { modifier(RiseIn(delay: delay)) }
}

/// Primary is a black pill; secondary is a thin outline.
public struct PillButtonStyle: ButtonStyle {
    private let primary: Bool
    private let large: Bool
    @Environment(\.isEnabled) private var isEnabled
    /// `large` is the full-width, thumb-sized version for the phone.
    public init(primary: Bool, large: Bool = false) {
        self.primary = primary
        self.large = large
    }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(PillLabelStyle())
            .font(Theme.font(large ? 17 : 14, .semibold))
            .foregroundStyle(primary ? Color.white : Theme.ink)
            .padding(.horizontal, large ? 24 : 20)
            .padding(.vertical, large ? 17 : 10)
            .lineLimit(1)
            .frame(maxWidth: large ? .infinity : nil)
            .fixedSize(horizontal: !large, vertical: false)
            .background(
                Capsule().fill(primary ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x2A2F2B), Theme.ink], startPoint: .top, endPoint: .bottom))
                                       : AnyShapeStyle(Color.white.opacity(0.92)))
                    .shadow(color: Theme.ink.opacity(primary ? 0.28 : 0.10), radius: configuration.isPressed ? 3 : 10, y: configuration.isPressed ? 1 : 6)
            )
            .overlay(Capsule().strokeBorder(primary ? Color.white.opacity(0.14) : Theme.ink.opacity(0.12), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

private struct PillLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.imageScale(.small).fontWeight(.bold)
            configuration.title
        }
    }
}

public struct Chip: View {
    private let text: String
    private let selected: Bool
    public init(_ text: String, selected: Bool = false) {
        self.text = text
        self.selected = selected
    }
    public var body: some View {
        Text(text)
            .font(Theme.font(12, .medium))
            .foregroundStyle(selected ? Color.white : Theme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(selected ? Theme.ink : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.ink.opacity(selected ? 0 : 0.3), lineWidth: 1))
            .fixedSize()
    }
}

public struct StatusPill: View {
    private let text: String
    private let active: Bool
    public init(_ text: String, active: Bool) {
        self.text = text
        self.active = active
    }
    public var body: some View {
        HStack(spacing: 6) {
            PulsingDot(color: active ? Theme.teal : Theme.muted.opacity(0.7), pulsing: !active)
            Text(text).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(active ? Theme.statusYellow : Color.white.opacity(0.85), in: Capsule())
        .shadow(color: Theme.ink.opacity(0.08), radius: 6, y: 3)
        .fixedSize()
    }
}

/// A line with a check mark when done and an empty ring when not.
public struct CheckRow: View {
    private let title: String
    private let detail: String?
    private let done: Bool
    public init(_ title: String, detail: String? = nil, done: Bool) {
        self.title = title
        self.detail = detail
        self.done = done
    }
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Theme.teal : Theme.muted.opacity(0.7))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                if let detail { Text(detail).font(Theme.font(12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
    }
}

/// A switch that stays readable on the soft background: black when on, grey when off.
public struct SoftToggleStyle: ToggleStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 12)
            Capsule()
                .fill(configuration.isOn ? Theme.ink : Theme.ink.opacity(0.22))
                .frame(width: 44, height: 26)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(Color.white).frame(width: 20, height: 20).padding(3)
                        .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
                }
                .animation(.easeInOut(duration: 0.15), value: configuration.isOn)
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// The maker's credit; opens the site in the browser.
public struct PoweredBy: View {
    public static let url = URL(string: "https://selamet.dev")!

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let size: CGFloat
    private let autoplay: Bool

    /// `autoplay` opens the mark once, shortly after it appears, and leaves it open.
    public init(size: CGFloat = 15, autoplay: Bool = false) {
        self.size = size
        self.autoplay = autoplay
    }

    public var body: some View {
        Link(destination: Self.url) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("by").font(Theme.font(size * 0.74, .medium)).foregroundStyle(Theme.muted)
                SiteMarkView(size: size, expanded: hovering)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if !autoplay { hovering = $0 } }
        .task {
            guard autoplay else { return }
            try? await Task.sleep(for: .milliseconds(450))
            hovering = true
        }
        #if os(iOS)
        // There is no hover on a phone, so the mark opens and closes once by itself.
        .task {
            guard !reduceMotion, !autoplay else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if Task.isCancelled { return }
            hovering = true
            try? await Task.sleep(for: .seconds(3))
            hovering = false
        }
        #endif
        .accessibilityLabel("by selamet.dev")
    }
}

/// A flat, full-width button with the same corners as the cards; for rows of equal actions.
public struct TileButtonStyle: ButtonStyle {
    private let primary: Bool
    @Environment(\.isEnabled) private var isEnabled

    public init(primary: Bool) { self.primary = primary }

    public func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        configuration.label
            .labelStyle(TileLabelStyle())
            .font(Theme.font(13, .semibold))
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 42)
            // Both are white; the main action is solid, the other one lets the background through.
            .background(shape.fill(Color.white.opacity(primary ? 1 : 0.6)))
            .overlay(shape.strokeBorder(Theme.ink.opacity(primary ? 0.14 : 0.08), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : (isEnabled ? 1 : 0.45))
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(shape)
    }
}

private struct TileLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.font(.system(size: 13, weight: .semibold))
            configuration.title
        }
    }
}

/// A round icon button for a header, such as settings.
public struct HeaderIconButton: View {
    private let symbol: String
    private let label: String
    private let action: () -> Void

    public init(symbol: String, label: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                .frame(width: 32, height: 32)
                .background(Color.white.opacity(0.7), in: Circle())
                .overlay(Circle().strokeBorder(Theme.ink.opacity(0.1), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
