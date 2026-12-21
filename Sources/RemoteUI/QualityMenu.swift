import RemoteKit
import SwiftUI

public extension StreamQuality {
    var title: String {
        switch self {
        case .sharp: return L("Keskin")
        case .balanced: return L("Dengeli")
        case .smooth: return L("Akıcı")
        case .saver: return L("Tasarruf")
        }
    }

    var detail: String {
        switch self {
        case .sharp: return L("Net yazı, saniyede 30 kare")
        case .balanced: return L("Tam boyut, saniyede 60 kare")
        case .smooth: return L("Küçük görüntü, saniyede 60 kare")
        case .saver: return L("Yavaş ya da kotalı bağlantı için")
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
            Picker(L("Görüntü kalitesi"), selection: $quality) {
                ForEach(StreamQuality.allCases, id: \.self) { option in
                    Text("\(option.title) · \(option.detail)").tag(option)
                }
            }
            .pickerStyle(.inline)
        } label: {
            label()
        }
        .accessibilityLabel(L("Görüntü kalitesi"))
        .accessibilityValue(quality.title)
    }
}
