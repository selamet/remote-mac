import RemoteKit
import SwiftUI

public extension StreamQuality {
    var title: String {
        switch self {
        case .sharp: return L("Sharp")
        case .balanced: return L("Balanced")
        case .smooth: return L("Smooth")
        case .saver: return L("Saver")
        }
    }

    var detail: String {
        switch self {
        case .sharp: return L("Crisp text, 30 frames a second")
        case .balanced: return L("Full size, 60 frames a second")
        case .smooth: return L("Small picture, 60 frames a second")
        case .saver: return L("For a slow or metered connection")
        }
    }

    /// Remembered between sessions.
    static var stored: StreamQuality {
        get {
            guard let raw = UserDefaults.standard.object(forKey: "stream.quality") as? Int else { return .balanced }
            return StreamQuality(rawValue: UInt8(clamping: raw)) ?? .balanced
        }
        set { UserDefaults.standard.set(Int(newValue.rawValue), forKey: "stream.quality") }
    }
}

/// A menu for choosing what the stream favours; the label is whatever the caller draws.
public struct QualityMenu<Label: View>: View {
    @Binding private var quality: StreamQuality
    private let label: () -> Label

    public init(quality: Binding<StreamQuality>, @ViewBuilder label: @escaping () -> Label) {
        _quality = quality
        self.label = label
    }

    public var body: some View {
        Menu {
            Picker(L("Picture quality"), selection: $quality) {
                ForEach(StreamQuality.allCases, id: \.self) { option in
                    Text("\(option.title) · \(option.detail)").tag(option)
                }
            }
            .pickerStyle(.inline)
        } label: {
            label()
        }
        .accessibilityLabel(L("Picture quality"))
        .accessibilityValue(quality.title)
    }
}
