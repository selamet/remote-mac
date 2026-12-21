import RemoteKit
import RemoteUI
import SwiftUI
import UIKit

/// The Mac's open apps in a row, like the bar at the top of Mission Control. Tap one to go to it.
struct AppStrip: View {
    let apps: [AppInfo]
    let open: (AppInfo) -> Void

    var body: some View {
        Group {
            if apps.isEmpty {
                Text(L("Uygulamalar alınıyor…")).font(Theme.font(13, .medium)).foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity).padding(.vertical, 22)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(apps) { app in
                            Button { open(app) } label: { tile(app) }
                                .buttonStyle(.plain)
                                .accessibilityLabel(app.name)
                                .accessibilityValue(app.isActive ? L("Önde") : "")
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 10)
                }
            }
        }
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
    }

    private func tile(_ app: AppInfo) -> some View {
        VStack(spacing: 6) {
            Group {
                if let image = UIImage(data: app.icon) {
                    Image(uiImage: image).resizable().interpolation(.high)
                } else {
                    // No picture came with it: the app's initial stands in.
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(0.18))
                        .overlay(Text(String(app.name.prefix(1)).uppercased()).font(Theme.display(20, .bold)).foregroundStyle(.white))
                }
            }
            .frame(width: 48, height: 48)
            Text(app.name).font(Theme.font(11, .medium)).foregroundStyle(.white).lineLimit(1)
                .frame(width: 68)
        }
        .padding(.horizontal, 4).padding(.vertical, 6)
        .background(app.isActive ? Color.white.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
    }
}
