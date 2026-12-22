import Darwin
import Foundation
import RemoteControlCore

// remote-mac: shares this Mac from a terminal. The signed app does the sharing (macOS ties Screen Recording and
// Accessibility to it); this command starts it in the background and drives it over the local control socket.

enum Exit {
    static let ok: Int32 = 0
    static let refused: Int32 = 1
    static let usage: Int32 = 2
    static let notRunning: Int32 = 3
}

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write(Data(("remote-mac: " + message + "\n").utf8))
    exit(code)
}

let appBundleID = "com.selametsamli.remotemac"
let arguments = Array(CommandLine.arguments.dropFirst())

let invocation: CLIInvocation
do {
    invocation = try CLIParser.parse(arguments)
} catch {
    fail("\(error)\n\n" + CLIParser.usage, Exit.usage)
}

/// Starts the app without a window when it is not running, then waits for its socket.
func connect(launching: Bool) -> ControlClient {
    if let client = try? ControlClient() { return client }
    guard launching else { fail("Remote Mac is not running. Start it with: remote-mac start", Exit.notRunning) }
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g", "-b", appBundleID, "--args", "-background", "YES"]
    open.standardError = FileHandle.nullDevice
    do { try open.run() } catch { fail("Couldn't start Remote Mac", Exit.notRunning) }
    open.waitUntilExit()
    guard open.terminationStatus == 0 else {
        fail("Remote Mac is not installed. Install it with: brew install --cask selamet/tap/remote-mac", Exit.notRunning)
    }
    let deadline = Date().addingTimeInterval(15)
    while Date() < deadline {
        if let client = try? ControlClient() { return client }
        usleep(200_000)
    }
    fail("Remote Mac did not answer. If an older version is running, quit it and try again.", Exit.notRunning)
}

func send(_ client: ControlClient, _ request: ControlRequest) -> ControlReply {
    do { return try client.send(request) } catch { fail("Remote Mac closed the connection", Exit.notRunning) }
}

func printJSON<T: Encodable>(_ value: T) {
    print((try? ControlCodec.pretty(value)) ?? "{}")
}

/// Black on white unless the terminal or the person asks for no colour.
let colorful = isatty(STDOUT_FILENO) == 1 && ProcessInfo.processInfo.environment["NO_COLOR"] == nil

switch invocation.action {
case .help:
    print(CLIParser.usage)

case .version:
    let version = (try? ControlClient()).flatMap { try? $0.send(ControlRequest(.status)).status.version }
    print("remote-mac " + (version.map { "(Remote Mac \($0))" } ?? "(Remote Mac not running)"))

case .completion(let shell):
    print(Completions.script(for: shell), terminator: "")

case .complete(let topic):
    // Quiet when the app is not running: the shell then simply offers nothing.
    guard let client = try? ControlClient(), let reply = try? client.send(ControlRequest(.status)) else { exit(Exit.ok) }
    Completions.candidates(topic, from: reply.status).forEach { print($0) }

case .uninstall:
    Uninstaller.run(yes: invocation.yes)

case .update(let checkOnly):
    Updater.run(checkOnly: checkOnly)

case .open:
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-b", appBundleID]
    try? open.run()
    open.waitUntilExit()
    exit(open.terminationStatus == 0 ? Exit.ok : Exit.notRunning)

case .link, .qr:
    let status = send(connect(launching: false), ControlRequest(.status)).status
    guard let link = status.link else {
        fail(status.sharing ? HostScreen.summary(status).joined(separator: "\n") : "Sharing is off. Turn it on with: remote-mac start",
             Exit.refused)
    }
    if invocation.action == .link {
        print(link)
    } else {
        TerminalQR(status.qr ?? link)?.lines(color: colorful).forEach { print($0) }
    }

case .request(let request):
    let needsApp = request.command == .start
    if request.command == .newKey, !invocation.yes {
        guard isatty(STDIN_FILENO) == 1 else { fail("new-key cuts every device off; pass --yes to go ahead", Exit.usage) }
        print("Every paired device will be cut off and has to scan the new code. Make a new key? [y/N] ", terminator: "")
        guard readLine()?.lowercased().hasPrefix("y") == true else { exit(Exit.refused) }
    }
    let reply = send(connect(launching: needsApp), request)
    if invocation.json {
        if CLIParser.listsDevices(arguments) { printJSON(reply.status.trusted) } else { printJSON(reply) }
    } else if let error = reply.error {
        fail(error, Exit.refused)
    } else if CLIParser.listsDevices(arguments) {
        HostScreen.devices(reply.status).forEach { print($0) }
    } else {
        HostScreen.summary(reply.status).forEach { print($0) }
    }
    exit(reply.ok ? Exit.ok : Exit.refused)

case .screen:
    guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else {
        // Piped: the same as status, so scripts get something useful.
        let reply = send(connect(launching: false), ControlRequest(.status))
        if invocation.json { printJSON(reply) } else { HostScreen.summary(reply.status).forEach { print($0) } }
        exit(Exit.ok)
    }
    LiveScreen(commands: connect(launching: true), color: colorful).run()
}
