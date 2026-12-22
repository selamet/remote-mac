import RemoteKit
import SwiftUI

/// The language the app speaks: the device's own, or one picked here. It changes on the spot.
public struct LanguagePicker: View {
    @ObservedObject private var language = AppLanguage.shared

    public init() {}

    private var current: String {
        guard let code = language.choice else { return L("Device language") }
        return L10n.languages.first { $0.code == code }?.name ?? code
    }

    private func choice(_ name: String, _ code: String?) -> some View {
        Button { language.choice = code } label: {
            if language.choice == code { Label(name, systemImage: "checkmark") } else { Text(verbatim: name) }
        }
    }

    public var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Language")).font(Theme.font(15, .semibold)).foregroundStyle(Theme.ink)
                Text(L("The app's language. It can follow the device's language or be picked separately."))
                    .font(Theme.font(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            #if os(macOS)
            Menu {
                choice(L("Device language"), nil)
                Divider()
                // Each language under its own name, so it can be found from any other.
                ForEach(L10n.languages, id: \.code) { choice($0.name, $0.code) }
            } label: {
                HStack(spacing: 6) {
                    Text(verbatim: current).font(Theme.font(14, .semibold))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color.white.opacity(0.9), in: Capsule())
                .overlay(Capsule().stroke(Theme.ink.opacity(0.12), lineWidth: 1))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L("Language"))
            .accessibilityValue(current)
            #else
            // On iOS the system's own menu picker reads well and behaves inside a sheet.
            Picker(L("Language"), selection: Binding(get: { language.choice ?? "" }, set: { language.choice = $0.isEmpty ? nil : $0 })) {
                Text(L("Device language")).tag("")
                ForEach(L10n.languages, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(Theme.ink)
            #endif
        }
    }
}
