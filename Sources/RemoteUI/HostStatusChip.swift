import RemoteKit
import SwiftUI

/// The Mac's processor and memory load in a small chip; it turns warm when the Mac runs hot.
public struct HostStatusChip: View {
    private let status: HostStatus
    private let compact: Bool

    /// `compact` shows the processor only, for narrow bars.
    public init(_ status: HostStatus, compact: Bool = false) {
        self.status = status
        self.compact = compact
    }

    private var hot: Bool { status.thermal >= 2 }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: hot ? "thermometer.high" : "cpu").font(.system(size: 11, weight: .semibold))
            Text(compact ? "%\(status.cpu)" : L("\(status.cpu)% · memory \(status.memory)%"))
                .font(Theme.font(12, .semibold)).monospacedDigit()
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(hot ? Theme.blush : Color.white.opacity(0.85), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.ink.opacity(0.1), lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("The Mac's processor load is \(status.cpu) percent, memory \(status.memory) percent") + (hot ? L(", the Mac is hot") : ""))
    }
}
