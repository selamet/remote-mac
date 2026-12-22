import Foundation

/// What `remote-mac` shows, as lines of text. Pure, so it can be checked without a terminal.
public enum HostScreen {
    public static let keys = "[q] quit, sharing stays on   [s] stop sharing   [x] end session   [n] new key"

    /// The whole screen for one state. `color` adds the ANSI codes a terminal draws the QR code with.
    public static func render(_ status: HostSnapshot, now: Date = Date(), color: Bool) -> [String] {
        var lines = [header(status), ""]
        if !status.sharing {
            lines += ["  Sharing is off. Nothing on this Mac listens on the network.", "", "  [s] start sharing   [q] quit"]
            return lines
        }
        if !status.permitted {
            lines += permissionLines(status) + ["", "  " + keys]
            return lines
        }
        if let problem = status.problem {
            lines += ["  " + problem, ""]
        }
        if let link = status.link, let qr = TerminalQR(status.qr ?? link) {
            lines += qr.lines(color: color).map { "  " + $0 }
            lines += ["", "  Scan with Remote Mac on your iPhone or iPad, or send this link to the device that will connect:", "  " + link, ""]
        } else if status.listening == false {
            lines += ["  Starting…", ""]
        }
        lines += details(status, now: now)
        for pending in status.pending {
            lines += ["", "  " + request(pending) + "   [a] allow   [d] deny"]
        }
        lines += ["", "  " + keys]
        return lines
    }

    /// A device met through the account has no code to compare; it asks with the email it signed in with.
    static func request(_ pending: HostSnapshot.Pending) -> String {
        pending.code.isEmpty
            ? "\(pending.device) asks through your account to connect."
            : "\(pending.device) wants to connect. Both screens show \(pending.code)."
    }

    static func header(_ status: HostSnapshot) -> String {
        let state = !status.sharing ? "sharing off" : status.session != nil ? "in use" : status.listening ? "sharing" : "waiting"
        let place = [status.name, status.address].compactMap { $0 }.joined(separator: " · ")
        return "  Remote Mac · \(state)" + (place.isEmpty ? "" : "   " + place)
    }

    static func permissionLines(_ status: HostSnapshot) -> [String] {
        var missing: [String] = []
        if !status.screenRecording { missing.append("Screen Recording") }
        if !status.accessibility { missing.append("Accessibility") }
        return [
            "  Remote Mac needs \(missing.joined(separator: " and ")) before it can be shared.",
            "  macOS only lets someone at this Mac grant them: open Remote Mac there, or use",
            "  System Settings > Privacy & Security. The app window walks through it.",
        ]
    }

    static func details(_ status: HostSnapshot, now: Date) -> [String] {
        let session = status.session.map { "\($0.device) · \(duration(now.timeIntervalSince($0.since)))" } ?? "none"
        let trusted = status.trusted.isEmpty ? "none yet" : status.trusted.map(\.name).joined(separator: ", ")
        return ["  Session   \(session)", "  Trusted   \(trusted)"]
    }

    /// `40 s`, `12 min`, `2 h 5 min`.
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return "\(minutes / 60) h" + (rest == 0 ? "" : " \(rest) min")
    }

    /// `remote-mac status`: a few lines for scripts and people alike.
    public static func summary(_ status: HostSnapshot, now: Date = Date()) -> [String] {
        var lines = [header(status).trimmingCharacters(in: .whitespaces)]
        if status.sharing && !status.permitted { lines += permissionLines(status).map { $0.trimmingCharacters(in: .whitespaces) } }
        if let problem = status.problem { lines.append(problem) }
        if status.sharing && status.permitted { lines += details(status, now: now).map { $0.trimmingCharacters(in: .whitespaces) } }
        for pending in status.pending { lines.append("Waiting: " + request(pending) + " (remote-mac allow \(pending.id.prefix(8)))") }
        return lines
    }

    /// `remote-mac devices`: one trusted device per line, with the id `forget` takes.
    public static func devices(_ status: HostSnapshot) -> [String] {
        guard !status.trusted.isEmpty else { return ["No trusted devices."] }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return status.trusted.map { "\(String($0.id.prefix(12)))  \(formatter.string(from: $0.added))  \($0.name)" }
    }
}
