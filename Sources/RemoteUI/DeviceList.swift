import SwiftUI
import RemoteKit

/// One line of the trusted-device list.
public struct DeviceRow: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let detail: String

    public init(id: String, name: String, detail: String) {
        self.id = id
        self.name = name
        self.detail = detail
    }
}

/// A small count next to a section title.
public struct CountBadge: View {
    private let count: Int

    public init(_ count: Int) { self.count = count }

    public var body: some View {
        Text("\(count)")
            .font(Theme.mono(11, .bold)).foregroundStyle(Theme.ink)
            .padding(.horizontal, 7).frame(minWidth: 22, minHeight: 20)
            .background(Theme.lemon, in: Capsule())
            .accessibilityLabel(L("\(count) cihaz"))
    }
}

/// The rows of a device list. At most `visibleRows` show at once; the rest scroll, so the list
/// never stretches the window it sits in.
public struct DeviceList: View {
    private let rows: [DeviceRow]
    private let visibleRows: Int
    private let remove: (DeviceRow) -> Void

    private static let rowHeight: CGFloat = 44
    private static let gap: CGFloat = 17

    public init(rows: [DeviceRow], visibleRows: Int = 3, remove: @escaping (DeviceRow) -> Void) {
        self.rows = rows
        self.visibleRows = visibleRows
        self.remove = remove
    }

    public var body: some View {
        let shown = min(rows.count, visibleRows)
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Divider().opacity(0.4).padding(.vertical, (Self.gap - 1) / 2) }
                    line(row)
                }
            }
        }
        .scrollIndicators(rows.count > visibleRows ? .visible : .hidden)
        .scrollDisabled(rows.count <= visibleRows)
        .frame(height: CGFloat(shown) * Self.rowHeight + CGFloat(max(shown - 1, 0)) * Self.gap)
    }

    private func line(_ row: DeviceRow) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.shield.fill").font(.system(size: 18)).foregroundStyle(Theme.teal)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.name).font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(row.detail).font(Theme.font(12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(L("Kaldır")) { remove(row) }
                .buttonStyle(PillButtonStyle(primary: false))
                .accessibilityLabel(L("\(row.name) cihazını kaldır"))
        }
        .frame(height: Self.rowHeight)
    }
}
