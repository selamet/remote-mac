import Darwin
import Foundation
import RemoteControlCore

/// The full-screen view: redrawn on every change the app reports, answering single keys.
final class LiveScreen {
    private let commands: ControlClient
    private let color: Bool
    private var askedForPermissions = false
    private var status: HostSnapshot?
    /// A line under the keys: the last answer that needs saying, such as a refusal.
    private var message: String?
    /// `n` asks once before making a new key.
    private var confirmingNewKey = false
    private var saved = termios()
    /// What is on the terminal now; the same text is not sent again, so nothing flickers.
    private var shown = ""

    init(commands: ControlClient, color: Bool) {
        self.commands = commands
        self.color = color
    }

    func run() -> Never {
        // A screen opened to share this Mac turns sharing on, as the app's own Share tab does.
        status = send(ControlRequest(.start))?.status
        let watcher: ControlClient
        do {
            watcher = try ControlClient()
            try watcher.write(ControlRequest(.watch))
        } catch {
            leave("Remote Mac closed the connection", code: 3)
        }
        enterRawMode()
        askForPermissionsOnce()
        draw()

        var fds = [pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0),
                   pollfd(fd: watcher.fileDescriptor, events: Int16(POLLIN), revents: 0)]
        while true {
            // Once a second at most, so the session's running time stays current.
            let ready = poll(&fds, nfds_t(fds.count), 1000)
            if ready < 0 {
                if errno == EINTR { shown = ""; draw(); continue }
                leave("The terminal went away", code: 1)
            }
            if fds[1].revents != 0 {
                do {
                    try watcher.fill()
                    while let reply = try watcher.takeReply() { status = reply.status }
                    askForPermissionsOnce()
                } catch {
                    leave("Remote Mac quit.", code: 0)
                }
            }
            if fds[0].revents != 0 {
                var byte: UInt8 = 0
                guard read(STDIN_FILENO, &byte, 1) == 1 else { leave(nil, code: 0) }
                key(byte)
            }
            draw()
        }
    }

    private func key(_ byte: UInt8) {
        let pressed = Character(UnicodeScalar(byte)).lowercased()
        let wasConfirming = confirmingNewKey
        confirmingNewKey = false
        message = nil
        switch pressed {
        case "q", "\u{3}", "\u{4}":
            leave(status?.sharing == true ? "Sharing stays on. remote-mac stop turns it off." : nil, code: 0)
        case "s":
            act(ControlRequest(status?.sharing == true ? .stop : .start))
        case "x":
            act(ControlRequest(.disconnect))
        case "p":
            if status?.permitted == false { openPermissions() }
        case "a", "d":
            act(ControlRequest(pressed == "a" ? .allow : .deny, argument: status?.pending.first?.id))
        case "n":
            if wasConfirming {
                act(ControlRequest(.newKey))
                message = "New key made. Every device has to scan the new code."
            } else {
                confirmingNewKey = true
                message = "Every paired device will be cut off. Press n again to make a new key."
            }
        default:
            break
        }
    }

    /// The first time sharing waits for permissions, their prompts and settings open by themselves.
    private func askForPermissionsOnce() {
        guard !askedForPermissions, let status, status.sharing, !status.permitted else { return }
        askedForPermissions = true
        openPermissions()
    }

    private func openPermissions() {
        act(ControlRequest(.permissions))
        message = "System Settings opened on this Mac's screen. Turn Remote Mac on there."
    }

    private func act(_ request: ControlRequest) {
        guard let reply = send(request) else { return }
        status = reply.status
        if let error = reply.error { message = error }
    }

    private func send(_ request: ControlRequest) -> ControlReply? {
        do { return try commands.send(request) } catch { leave("Remote Mac quit.", code: 0) }
    }

    private func draw() {
        var size = winsize()
        let columns = ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0 && size.ws_col > 0 ? Int(size.ws_col) : 100
        var lines = status.map { HostScreen.render($0, color: color, width: columns) } ?? ["  Waiting for Remote Mac…"]
        if let message { lines += ["", "  " + message] }
        let fitted = lines.map { line -> String in
            // QR lines carry escape codes and the link is there to be copied: those wrap, the rest fit the width.
            line.contains("\u{1B}[") || line.contains("://") || line.count <= columns
                ? line : String(line.prefix(max(columns - 1, 1))) + "…"
        }
        let text = "\u{1B}[H\u{1B}[2J" + fitted.joined(separator: "\r\n")
        guard text != shown else { return }
        shown = text
        FileHandle.standardOutput.write(Data(text.utf8))
    }

    private func enterRawMode() {
        tcgetattr(STDIN_FILENO, &saved)
        var raw = saved
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG)
        withUnsafeMutableBytes(of: &raw.c_cc) { cc in
            cc[Int(VMIN)] = 1
            cc[Int(VTIME)] = 0
        }
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw)
        // The alternate screen keeps the terminal's history as it was; the cursor hides while drawing.
        FileHandle.standardOutput.write(Data("\u{1B}[?1049h\u{1B}[?25l".utf8))
        Restore.saved = saved
        for sig in [SIGTERM, SIGHUP] {
            signal(sig) { _ in
                Restore.terminal()
                exit(0)
            }
        }
        // A resize interrupts poll, which redraws.
        signal(SIGWINCH) { _ in }
    }

    private func leave(_ note: String?, code: Int32) -> Never {
        Restore.terminal()
        if let note { print(note) }
        exit(code)
    }
}

/// What a signal handler needs to put the terminal back; plain globals, since handlers capture nothing.
enum Restore {
    nonisolated(unsafe) static var saved: termios?

    static func terminal() {
        FileHandle.standardOutput.write(Data("\u{1B}[?25h\u{1B}[?1049l".utf8))
        if var saved { tcsetattr(STDIN_FILENO, TCSAFLUSH, &saved) }
    }
}
