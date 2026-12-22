import Foundation

/// Tab completion for zsh, bash and fish. The scripts list the commands themselves; device names and waiting
/// devices come from the running app through `remote-mac __complete`, so they are always current.
public enum Shell: String, CaseIterable, Sendable {
    case zsh, bash, fish
}

/// What `__complete` lists.
public enum CompletionTopic: String, CaseIterable, Sendable {
    /// Trusted devices, by name: what `forget` takes.
    case devices
    /// Devices waiting for an answer, by id: what `allow` and `deny` take.
    case pending
}

public enum Completions {
    /// The commands and what each does, in the order help shows them.
    public static let commands: [(name: String, summary: String)] = [
        ("start", "Turn sharing on"),
        ("stop", "Turn sharing off"),
        ("status", "Show sharing, the session and waiting devices"),
        ("devices", "List trusted devices"),
        ("allow", "Let a waiting device in"),
        ("deny", "Turn a waiting device away"),
        ("forget", "Make a trusted device ask again"),
        ("disconnect", "End the current session"),
        ("new-key", "Make a new pairing key"),
        ("permissions", "Open the settings for missing permissions"),
        ("update", "Install the newest version"),
        ("uninstall", "Remove Remote Mac from this Mac"),
        ("link", "Print the pairing link"),
        ("qr", "Print the pairing QR code"),
        ("open", "Open the Remote Mac window"),
        ("completion", "Print tab completion for zsh, bash or fish"),
    ]

    public static let options: [(name: String, summary: String)] = [
        ("--json", "Print the answer as JSON"),
        ("--yes", "Do not ask before new-key"),
        ("--help", "Show help"),
        ("--version", "Show the version"),
    ]

    /// One line per candidate, `value<TAB>description`, for the scripts to read.
    public static func candidates(_ topic: CompletionTopic, from status: HostSnapshot) -> [String] {
        func clean(_ text: String) -> String {
            text.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        }
        switch topic {
        case .devices:
            return status.trusted.map { clean($0.name) + "\ttrusted device" }
        case .pending:
            return status.pending.map {
                String($0.id.prefix(8)) + "\t" + clean($0.device) + ($0.code.isEmpty ? "" : ", code \($0.code)")
            }
        }
    }

    public static func script(for shell: Shell) -> String {
        switch shell {
        case .zsh: return zsh
        case .bash: return bash
        case .fish: return fish
        }
    }

    private static func zshQuoted(_ text: String) -> String {
        text.replacingOccurrences(of: ":", with: "\\:").replacingOccurrences(of: "'", with: "'\\''")
    }

    private static var zsh: String {
        let commandLines = commands.map { "    '\($0.name):\(zshQuoted($0.summary))'" }.joined(separator: "\n")
        let optionLines = options.map { "'\($0.name)[\(zshQuoted($0.summary))]'" }.joined(separator: " ")
        return """
        #compdef remote-mac
        # Tab completion for remote-mac. Load with: eval "$(remote-mac completion zsh)", or put this file on $fpath as _remote-mac.

        _remote_mac_from_app() {
          local -a lines
          lines=("${(@f)$(remote-mac __complete $1 2>/dev/null)}")
          lines=(${lines:#})
          lines=("${(@)lines//:/\\:}")
          reply=("${(@)lines//$'\\t'/:}")
        }

        _remote_mac() {
          local -a commands reply
          commands=(
        \(commandLines)
          )
          if (( CURRENT == 2 )); then
            _describe -t commands 'remote-mac command' commands
            _arguments \(optionLines)
            return
          fi
          case $words[2] in
            forget)
              _remote_mac_from_app devices
              _describe -t devices 'trusted device' reply ;;
            allow|deny)
              _remote_mac_from_app pending
              _describe -t pending 'waiting device' reply ;;
            completion)
              _values 'shell' zsh bash fish ;;
            *)
              _arguments \(optionLines) ;;
          esac
        }

        if [[ $funcstack[1] == _remote-mac ]]; then
          _remote_mac "$@"
        else
          compdef _remote_mac remote-mac
        fi

        """
    }

    private static var bash: String {
        let words = (commands.map(\.name) + options.map(\.name)).joined(separator: " ")
        let optionWords = options.map(\.name).joined(separator: " ")
        return """
        # Tab completion for remote-mac. Load with: eval "$(remote-mac completion bash)"
        _remote_mac() {
          local cur="${COMP_WORDS[COMP_CWORD]}" IFS=$'\\n'
          if [ "$COMP_CWORD" -eq 1 ]; then
            COMPREPLY=($(IFS=' '; compgen -W "\(words)" -- "$cur"))
            return
          fi
          case "${COMP_WORDS[1]}" in
            forget)
              COMPREPLY=($(compgen -W "$(remote-mac __complete devices 2>/dev/null | cut -f1)" -- "$cur"))
              local i
              for i in "${!COMPREPLY[@]}"; do COMPREPLY[$i]="$(printf '%q' "${COMPREPLY[$i]}")"; done ;;
            allow|deny)
              COMPREPLY=($(compgen -W "$(remote-mac __complete pending 2>/dev/null | cut -f1)" -- "$cur")) ;;
            completion)
              COMPREPLY=($(IFS=' '; compgen -W "zsh bash fish" -- "$cur")) ;;
            *)
              COMPREPLY=($(IFS=' '; compgen -W "\(optionWords)" -- "$cur")) ;;
          esac
        }
        complete -F _remote_mac remote-mac

        """
    }

    private static var fish: String {
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "\\'") + "'" }
        let names = commands.map(\.name).joined(separator: " ")
        var lines = [
            "# Tab completion for remote-mac. Load with: remote-mac completion fish | source",
            "complete -c remote-mac -f",
        ]
        lines += commands.map { "complete -c remote-mac -n 'not __fish_seen_subcommand_from \(names)' -a \($0.name) -d \(quoted($0.summary))" }
        lines += options.map { "complete -c remote-mac -l \($0.name.dropFirst(2)) -d \(quoted($0.summary))" }
        lines += [
            "complete -c remote-mac -n '__fish_seen_subcommand_from forget' -a '(remote-mac __complete devices 2>/dev/null)'",
            "complete -c remote-mac -n '__fish_seen_subcommand_from allow deny' -a '(remote-mac __complete pending 2>/dev/null)'",
            "complete -c remote-mac -n '__fish_seen_subcommand_from completion' -a 'zsh bash fish'",
        ]
        return lines.joined(separator: "\n") + "\n"
    }
}
