import Foundation

/// What `remote-mac` shows, as lines of text. Pure, so it can be checked without a terminal.
public enum HostScreen {
    public static let keys = "[q] quit, sharing stays on   [s] stop sharing   [x] end session   [n] new key"

    /// The live screen's palette: 256-colour codes every macOS terminal draws.
    struct Ink {
        let on: Bool
        func paint(_ text: String, _ code: String) -> String { on ? "\u{1B}[\(code)m" + text + "\u{1B}[0m" : text }
        func bold(_ text: String) -> String { paint(text, "1") }
        func dim(_ text: String) -> String { paint(text, "2") }
        func teal(_ text: String) -> String { paint(text, "38;5;73") }
        func green(_ text: String) -> String { paint(text, "38;5;71") }
        func amber(_ text: String) -> String { paint(text, "38;5;179") }
        func red(_ text: String) -> String { paint(text, "38;5;167") }
        func link(_ text: String) -> String { paint(text, "4;38;5;73") }
        /// A key to press, drawn as a small chip: `[q]` without colour.
        func key(_ letter: String) -> String { on ? "\u{1B}[1;38;5;235;48;5;250m \(letter) \u{1B}[0m" : "[\(letter)]" }
    }

    /// How many columns a line takes once its escape codes are left out.
    public static func visibleWidth(_ line: String) -> Int {
        line.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression).count
    }

    /// The whole screen for one state, at most `width` columns wide. `color` adds ANSI codes.
    public static func render(_ status: HostSnapshot, now: Date = Date(), color: Bool, width: Int = 80) -> [String] {
        let ink = Ink(on: color)
        let inner = max(min(width, 78) - 4, 30)
        var lines = banner(status, ink: ink, inner: inner) + [""]
        if let update = status.update {
            lines += ["  " + ink.teal("↑") + " Remote Mac \(update) is out. " + ink.dim("Install it with: remote-mac update"), ""]
        }
        if !status.sharing {
            lines += ["  " + ink.bold("Sharing is off."), "  " + ink.dim("Nothing on this Mac listens on the network."), ""]
            lines += keyBars([("s", "start sharing"), ("q", "quit")], ink: ink, width: width)
            return lines
        }
        if !status.permitted {
            lines += permissionLines(status, ink: ink) + [""] + keyBars([("p", "open the settings again")] + liveKeys, ink: ink, width: width)
            return lines
        }
        if let problem = status.problem {
            lines += ["  " + ink.amber("!") + "  " + problem, ""]
        }
        if let link = status.link, let qr = TerminalQR(status.qr ?? link) {
            lines += qr.lines(color: color).map { "  " + $0 }
            lines += ["", "  Scan with Remote Mac on your iPhone or iPad,", "  " + ink.dim("or send this link to the device that will connect:"),
                      "  " + ink.link(link), ""]
        } else if status.listening == false {
            lines += ["  " + ink.dim("Starting…"), ""]
        }
        lines += details(status, now: now, ink: ink)
        for pending in status.pending {
            lines += ["", "  " + ink.amber("┃") + " " + ink.bold(request(pending)),
                      "  " + ink.amber("┃") + " " + keyBar([("a", "allow"), ("d", "deny")], ink: ink, indent: "")]
        }
        lines += [""] + keyBars(liveKeys, ink: ink, width: width)
        return lines
    }

    static let liveKeys = [("q", "quit, sharing stays on"), ("s", "stop sharing"), ("x", "end session"), ("n", "new key")]

    /// Keys and what they do, on as many lines as the width needs.
    static func keyBars(_ keys: [(String, String)], ink: Ink, width: Int, indent: String = "  ") -> [String] {
        var lines: [String] = []
        var line = indent
        var used = indent.count
        for (letter, label) in keys {
            let item = ink.key(letter) + " " + (letter == "a" || letter == "d" ? label : ink.dim(label))
            let size = 3 + 1 + label.count
            if used > indent.count && used + 3 + size > width {
                lines.append(line)
                line = indent
                used = indent.count
            }
            if used > indent.count { line += "   "; used += 3 }
            line += item
            used += size
        }
        return lines + [line]
    }

    static func keyBar(_ keys: [(String, String)], ink: Ink, indent: String = "  ") -> String {
        keyBars(keys, ink: ink, width: .max, indent: indent)[0]
    }

    /// A device met through the account has no code to compare; it asks with the email it signed in with.
    static func request(_ pending: HostSnapshot.Pending) -> String {
        pending.code.isEmpty
            ? "\(pending.device) asks through your account to connect."
            : "\(pending.device) wants to connect. Both screens show \(pending.code)."
    }

    static func state(_ status: HostSnapshot) -> String {
        !status.sharing ? "sharing off" : status.session != nil ? "in use" : status.listening ? "sharing" : "waiting"
    }

    /// One plain line, for `remote-mac status`.
    static func header(_ status: HostSnapshot) -> String {
        let place = [status.name, status.address].compactMap { $0 }.joined(separator: " · ")
        return "  Remote Mac · \(state(status))" + (place.isEmpty ? "" : "   " + place)
    }

    /// The framed title: the name, the state as a coloured dot, and where this Mac can be found.
    static func banner(_ status: HostSnapshot, ink: Ink, inner: Int) -> [String] {
        let label = state(status)
        let dot: String
        switch label {
        case "sharing": dot = ink.green("●")
        case "in use": dot = ink.teal("●")
        case "waiting": dot = ink.amber("●")
        default: dot = ink.dim("○")
        }
        let title = " Remote Mac "
        let badge = " ● \(label) "
        let fill = max(inner - 1 - title.count - badge.count - 1, 1)
        let top = "  " + ink.dim("╭─") + ink.bold(title) + ink.dim(String(repeating: "─", count: fill))
            + " " + dot + " " + label + " " + ink.dim("─╮")
        var place = [status.name, status.address].compactMap { $0 }.joined(separator: " · ")
        if place.isEmpty { place = "this Mac" }
        if place.count > inner - 4 { place = String(place.prefix(inner - 5)) + "…" }
        let middle = "  " + ink.dim("│") + "  " + ink.teal(place) + String(repeating: " ", count: inner - 2 - place.count) + ink.dim("│")
        let bottom = "  " + ink.dim("╰" + String(repeating: "─", count: inner) + "╯")
        return [top, middle, bottom]
    }

    static func permissionLines(_ status: HostSnapshot, ink: Ink) -> [String] {
        func row(_ granted: Bool, _ name: String, _ purpose: String) -> String {
            "    " + (granted ? ink.green("✓") : ink.red("✗")) + "  " + (granted ? ink.dim(name) : ink.bold(name))
                + String(repeating: " ", count: max(20 - name.count, 1)) + ink.dim(purpose)
        }
        return [
            "  " + ink.bold("Two permissions first"),
            "  " + ink.dim("macOS lets only someone at this Mac turn them on."),
            "",
            row(status.screenRecording, "Screen Recording", "so the other device can see this screen"),
            row(status.accessibility, "Accessibility", "so it can use the mouse and keyboard"),
            "",
            "  The settings open on this Mac's screen; turn Remote Mac on there.",
            "  " + ink.dim("This screen moves on by itself. Screen Recording may ask for a restart."),
        ]
    }

    /// The plain sentence `remote-mac status` prints.
    static func permissionSentence(_ status: HostSnapshot) -> [String] {
        var missing: [String] = []
        if !status.screenRecording { missing.append("Screen Recording") }
        if !status.accessibility { missing.append("Accessibility") }
        return [
            "Remote Mac needs \(missing.joined(separator: " and ")) before it can be shared.",
            "macOS only lets someone at this Mac grant them: open Remote Mac there, or use",
            "System Settings > Privacy & Security.",
        ]
    }

    static func details(_ status: HostSnapshot, now: Date, ink: Ink = Ink(on: false)) -> [String] {
        let session = status.session.map { ink.teal($0.device) + ink.dim(" · ") + duration(now.timeIntervalSince($0.since)) } ?? ink.dim("none")
        let trusted = status.trusted.isEmpty ? ink.dim("none yet") : status.trusted.map(\.name).joined(separator: ink.dim(", "))
        return ["  " + ink.dim("Session") + "   " + session, "  " + ink.dim("Trusted") + "   " + trusted]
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
        if status.sharing && !status.permitted { lines += permissionSentence(status) }
        if let problem = status.problem { lines.append(problem) }
        if let update = status.update { lines.append("Remote Mac \(update) is out. Install it with: remote-mac update") }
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
