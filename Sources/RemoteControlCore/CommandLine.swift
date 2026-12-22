import Foundation

/// What `remote-mac` was asked to do, read from its arguments.
public enum CLIAction: Equatable, Sendable {
    /// The live screen: QR code, waiting devices, keys.
    case screen
    /// Send one request to the app and print the result.
    case request(ControlRequest)
    /// Print only the pairing link, for pasting or piping.
    case link
    /// Print the QR code once and exit.
    case qr
    /// Bring the app's window forward.
    case open
    /// Remove the app and everything it left on this Mac.
    case uninstall
    /// Install the newest version; with `check`, only say whether there is one.
    case update(check: Bool)
    case help
    case version
    /// Print the tab completion script for a shell.
    case completion(Shell)
    /// For the completion scripts: list devices from the running app, one per line.
    case complete(CompletionTopic)
}

public struct CLIInvocation: Equatable, Sendable {
    public var action: CLIAction
    /// Print the app's JSON instead of text.
    public var json = false
    /// Skip the question before making a new key.
    public var yes = false

    public init(action: CLIAction, json: Bool = false, yes: Bool = false) {
        self.action = action
        self.json = json
        self.yes = yes
    }
}

public struct CLIUsageError: Error, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

public enum CLIParser {
    public static let usage = """
    Usage: remote-mac [command] [--json]

    With no command, shows this Mac's pairing code and who is asking to connect, and starts sharing.

    Commands:
      start               Turn sharing on
      stop                Turn sharing off; nothing listens on the network afterwards
      status              Whether sharing is on, the session, devices waiting
      devices             Trusted devices with their ids
      allow [id]          Let a waiting device in (the oldest without an id)
      deny [id]           Turn a waiting device away
      forget <name|id>    Make a trusted device ask again next time
      disconnect          End the current session
      permissions         Open the settings for missing permissions on this Mac
      new-key             Make a new pairing key; every device has to pair again
      link                Print the pairing link
      qr                  Print the pairing QR code
      open                Open the Remote Mac window
      completion <shell>  Print tab completion for zsh, bash or fish
      update [--check]    Install the newest version of Remote Mac, or only check for one
      uninstall           Remove Remote Mac and everything it left on this Mac

    Options:
      --json              Print the app's answer as JSON (status, devices and the commands that change something)
      --yes               Do not ask before new-key or uninstall
      -h, --help          Show this help
      --version           Show the version
    """

    public static func parse(_ arguments: [String]) throws -> CLIInvocation {
        var words: [String] = []
        var json = false, yes = false
        for argument in arguments {
            switch argument {
            case "--json": json = true
            case "--yes", "-y": yes = true
            case "-h", "--help", "help": return CLIInvocation(action: .help)
            case "--version", "-v", "version": return CLIInvocation(action: .version)
            default:
                // `--check` belongs to `update`, which reads it from its own words.
                if argument.hasPrefix("-") && argument != "--check" { throw CLIUsageError("Unknown option \(argument)") }
                words.append(argument)
            }
        }
        guard let command = words.first else { return CLIInvocation(action: .screen, json: json) }
        let rest = Array(words.dropFirst())
        if command != "update", words.contains("--check") { throw CLIUsageError("Unknown option --check") }
        func noArgument(_ action: CLIAction) throws -> CLIAction {
            guard rest.isEmpty else { throw CLIUsageError("\(command) takes no argument") }
            return action
        }
        let action: CLIAction
        switch command {
        case "start": action = try noArgument(.request(ControlRequest(.start)))
        case "stop": action = try noArgument(.request(ControlRequest(.stop)))
        case "status": action = try noArgument(.request(ControlRequest(.status)))
        case "devices": action = try noArgument(.request(ControlRequest(.status)))
        case "disconnect": action = try noArgument(.request(ControlRequest(.disconnect)))
        case "new-key": action = try noArgument(.request(ControlRequest(.newKey)))
        case "permissions": action = try noArgument(.request(ControlRequest(.permissions)))
        case "link": action = try noArgument(.link)
        case "qr": action = try noArgument(.qr)
        case "open": action = try noArgument(.open)
        case "uninstall": action = try noArgument(.uninstall)
        case "update":
            guard rest.isEmpty || rest == ["--check"] else { throw CLIUsageError("update takes only --check") }
            action = .update(check: !rest.isEmpty)
        case "completion":
            guard rest.count == 1, let shell = Shell(rawValue: rest[0]) else {
                throw CLIUsageError("completion needs a shell: zsh, bash or fish")
            }
            action = .completion(shell)
        case "__complete":
            guard rest.count == 1, let topic = CompletionTopic(rawValue: rest[0]) else {
                throw CLIUsageError("__complete needs devices or pending")
            }
            action = .complete(topic)
        case "allow", "deny":
            guard rest.count <= 1 else { throw CLIUsageError("\(command) takes at most one id") }
            action = .request(ControlRequest(command == "allow" ? .allow : .deny, argument: rest.first))
        case "forget":
            // A device name may have spaces and arrive unquoted.
            guard !rest.isEmpty else { throw CLIUsageError("forget needs a device name or id; see remote-mac devices") }
            action = .request(ControlRequest(.forget, argument: rest.joined(separator: " ")))
        default:
            throw CLIUsageError("Unknown command \(command)")
        }
        return CLIInvocation(action: action, json: json, yes: yes)
    }

    /// `devices` and `status` send the same request; this tells them apart for printing.
    public static func listsDevices(_ arguments: [String]) -> Bool {
        arguments.first { !$0.hasPrefix("-") } == "devices"
    }
}
