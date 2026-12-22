import Foundation

/// What `remote-mac uninstall` removes, worked out without touching anything so it can be listed and checked first.
public enum Uninstall {
    public static let bundleID = "com.selametsamli.remotemac"
    /// The line the installer puts above what it adds to a shell's startup file.
    public static let marker = "# Added by the Remote Mac installer"
    /// The keychain services the app keeps its keys under: this Mac's own, and those of Macs it connects to.
    public static let keychainServices = ["\(bundleID).host", "\(bundleID).client"]
    public static let preferenceDomains = [bundleID, "\(bundleID).client"]

    public enum Step: Equatable, Sendable {
        /// The app itself, moved to the Trash.
        case app(String)
        /// A `remote-mac` link that points into the app.
        case link(String)
        /// A folder or file of the app's, moved to the Trash.
        case trash(String)
        case preferences
        case keychain
        /// Screen Recording and Accessibility, reset so a later install asks again.
        case permissions
        /// The installer's block in a shell startup file.
        case shellBlock(String)
        /// An install made with Homebrew: Homebrew removes the app, the command and the completions itself.
        case homebrew

        public var summary: String {
            switch self {
            case .app(let path): "Move \(path) to the Trash"
            case .link(let path): "Remove the command link \(path)"
            case .trash(let path): "Move \(path) to the Trash"
            case .preferences: "Delete the app's settings"
            case .keychain: "Delete its keys from the keychain; devices that paired with this Mac have to pair again"
            case .permissions: "Reset its Screen Recording and Accessibility permissions"
            case .shellBlock(let path): "Remove the installer's lines from \(path)"
            case .homebrew: "Remove the app, the command and its completions with: brew uninstall --cask remote-mac"
            }
        }
    }

    /// Everything to remove, in the order it is removed. Only what exists is listed, except the settings, keychain
    /// entries and permissions, which are cheap to clear and hard to see from here.
    public static func plan(home: String, app: String, exists: (String) -> Bool, linkTarget: (String) -> String?,
                            hasInstallerBlock: (String) -> Bool) -> [Step] {
        var steps: [Step] = []
        let homebrew = ["/opt/homebrew/Caskroom/remote-mac", "/usr/local/Caskroom/remote-mac"].contains(where: exists)
        for directory in ["/usr/local/bin", "\(home)/.local/bin", "/opt/homebrew/bin"] where !homebrew {
            let path = directory + "/remote-mac"
            if exists(path), let target = linkTarget(path), target.contains("Remote Mac.app/") { steps.append(.link(path)) }
        }
        let library = home + "/Library"
        for path in ["\(library)/Application Support/RemoteMac", "\(library)/Caches/\(bundleID)", "\(library)/Caches/\(bundleID).host",
                     "\(library)/HTTPStorages/\(bundleID)", "\(library)/HTTPStorages/\(bundleID).host",
                     "\(library)/Saved Application State/\(bundleID).savedState", "\(home)/.config/fish/completions/remote-mac.fish"]
        where exists(path) {
            steps.append(.trash(path))
        }
        steps += [.preferences, .keychain]
        for rc in ["\(home)/.zshrc", "\(home)/.bash_profile"] where exists(rc) && hasInstallerBlock(rc) {
            steps.append(.shellBlock(rc))
        }
        if homebrew { steps.append(.homebrew) } else if exists(app) { steps.append(.app(app)) }
        steps.append(.permissions)
        return steps
    }

    /// The startup file without the installer's block: the marker, the lines the installer writes under it, and the
    /// empty line it put before it. `nil` when there is no block. Lines that are not the installer's stay.
    public static func removingInstallerBlock(from text: String) -> String? {
        var lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: marker) else { return nil }
        var end = start + 1
        func ours(_ line: String, first: Bool) -> Bool {
            (first && line.hasPrefix("export PATH=\"") && line.hasSuffix(":$PATH\""))
                || (line.hasPrefix("fpath=(\"") && line.contains("Remote Mac.app/Contents/Resources/completions"))
                || line == "autoload -Uz compinit && compinit -i"
                || line == "command -v remote-mac >/dev/null && eval \"$(remote-mac completion bash)\""
        }
        while end < lines.count, ours(lines[end], first: end == start + 1) { end += 1 }
        var from = start
        if from > 0, lines[from - 1].isEmpty { from -= 1 }
        lines.removeSubrange(from..<end)
        return lines.joined(separator: "\n")
    }
}
