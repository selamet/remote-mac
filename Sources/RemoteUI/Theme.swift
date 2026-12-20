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

    /// Urbanist when installed, otherwise the system font.
    public static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font.custom("Urbanist", size: size).weight(weight)
    }
}

public struct SoftBackground: View {
    public init() {}
    public var body: some View {
        LinearGradient(colors: [Theme.mint, Theme.lemon, Theme.cream, Theme.blush], startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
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
        content
            .padding(padding)
            .background(Color.white.opacity(0.62), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Color.white.opacity(0.8), lineWidth: 1))
    }
}

/// Primary is a black pill; secondary is a thin outline.
public struct PillButtonStyle: ButtonStyle {
    private let primary: Bool
    @Environment(\.isEnabled) private var isEnabled
    public init(primary: Bool) { self.primary = primary }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(14, .semibold))
            .foregroundStyle(primary ? Color.white : Theme.ink)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .background(primary ? Theme.ink : Color.white.opacity(0.85), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.ink.opacity(primary ? 0 : 0.55), lineWidth: 1.2))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(Capsule())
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
            Circle().fill(active ? Theme.teal : Theme.muted.opacity(0.6)).frame(width: 7, height: 7)
            Text(text).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(active ? Theme.statusYellow : Color.white.opacity(0.7), in: Capsule())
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

    public init() {}

    public var body: some View {
        Link(destination: Self.url) {
            (Text("Powered by ").foregroundStyle(Theme.muted) + Text("selamet.dev").foregroundStyle(Theme.ink).underline())
                .font(Theme.font(11, .semibold))
        }
        .accessibilityLabel("Powered by selamet.dev")
    }
}
