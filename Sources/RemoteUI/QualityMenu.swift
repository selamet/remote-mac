import RemoteKit
import SwiftUI

public extension StreamQuality {
    var title: String {
        switch self {
        case .sharp: return "Keskin"
        case .balanced: return "Dengeli"
        case .smooth: return "Akıcı"
        case .saver: return "Tasarruf"
        }
    }

    var detail: String {
        switch self {
        case .sharp: return "Net yazı, saniyede 30 kare"
        case .balanced: return "Tam boyut, saniyede 60 kare"
        case .smooth: return "Küçük görüntü, saniyede 60 kare"
        case .saver: return "Yavaş ya da kotalı bağlantı için"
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
            Picker("Görüntü kalitesi", selection: $quality) {
                ForEach(StreamQuality.allCases, id: \.self) { option in
                    Text("\(option.title) · \(option.detail)").tag(option)
                }
            }
            .pickerStyle(.inline)
        } label: {
            label()
        }
        .accessibilityLabel("Görüntü kalitesi")
        .accessibilityValue(quality.title)
    }
}
