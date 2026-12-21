import Foundation

public enum DurationText {
    /// "45 sn", "12 dk", "1 sa 30 dk".
    public static func short(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        if total < 60 { return L("\(total) sn") }
        let minutes = total / 60
        if minutes < 60 { return L("\(minutes) dk") }
        let rest = minutes % 60
        return rest == 0 ? L("\(minutes / 60) sa") : L("\(minutes / 60) sa \(rest) dk")
    }
}
