import RemoteClientCore
import RemoteUI
import SwiftUI

/// The keys a phone keyboard lacks: modifiers that apply to the next key, Esc, Tab, arrows and a
/// few ready-made shortcuts. Sits just above the system keyboard, or at the bottom without it.
struct KeyBar: View {
    @ObservedObject var model: AppModel
    let close: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                key(symbol: model.keyboardUp ? "keyboard.chevron.compact.down" : "keyboard",
                    label: model.keyboardUp ? "Klavyeyi kapat" : "Klavyeyi aç") {
                    model.toggleKeyboard()
                }
                divider
                key("esc", label: "Escape") { model.press(.escape) }
                key("tab", label: "Tab") { model.press(.tab) }
                divider
                modifier("⌘", .command, label: "Command")
                modifier("⌥", .option, label: "Option")
                modifier("⌃", .control, label: "Control")
                modifier("⇧", .shift, label: "Shift")
                divider
                key(symbol: "arrow.left", label: "Sol ok") { model.press(.left) }
                key(symbol: "arrow.down", label: "Aşağı ok") { model.press(.down) }
                key(symbol: "arrow.up", label: "Yukarı ok") { model.press(.up) }
                key(symbol: "arrow.right", label: "Sağ ok") { model.press(.right) }
                divider
                key("Yapıştır", label: "Telefondaki metni Mac'e yapıştır") { model.pasteFromPhone() }
                key("⌘ tab", label: "Uygulama değiştir") { model.shortcut([.command], .tab) }
                key("Spotlight", label: "Spotlight") { model.shortcut([.command], .space) }
                key("Mission Control", label: "Mission Control") { model.shortcut([.control], .up) }
                divider
                Button { model.autoKeyboard.toggle() } label: {
                    Text("Oto klavye").font(Theme.font(14, .semibold)).fixedSize()
                        .padding(.horizontal, 12).frame(minHeight: 38)
                        .foregroundStyle(model.autoKeyboard ? Theme.ink : .white)
                        .background(model.autoKeyboard ? Theme.lemon : Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Yazı alanına dokununca klavyeyi kendiliğinden aç")
                .accessibilityValue(model.autoKeyboard ? "Açık" : "Kapalı")
                key(symbol: "xmark", label: "Tuş çubuğunu gizle", action: close)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
        }
        .background(.black.opacity(0.72))
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.16)).frame(width: 1, height: 22).padding(.horizontal, 2)
    }

    private func modifier(_ glyph: String, _ modifier: KeyModifier, label: String) -> some View {
        let armed = model.composer.armed.contains(modifier)
        return Button { model.toggle(modifier) } label: {
            Text(glyph).font(.system(size: 17, weight: .semibold))
                .frame(minWidth: 40, minHeight: 38)
                .foregroundStyle(armed ? Theme.ink : .white)
                .background(armed ? Theme.lemon : Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(armed ? "Sonraki tuşa uygulanacak" : "")
        .accessibilityAddTraits(armed ? .isSelected : [])
    }

    private func key(_ title: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.font(14, .semibold)).fixedSize()
                .padding(.horizontal, 12).frame(minWidth: 40, minHeight: 38)
                .foregroundStyle(.white)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func key(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                .frame(minWidth: 40, minHeight: 38)
                .foregroundStyle(.white)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
