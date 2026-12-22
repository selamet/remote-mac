import Darwin
import Foundation
import RemoteControlCore

/// `remote-mac uninstall`: lists what Remote Mac left on this Mac, asks, then removes it. Files go to the Trash.
enum Uninstaller {
    static func run(yes: Bool) -> Never {
        let environment = ProcessInfo.processInfo.environment
        let home = environment["HOME"] ?? NSHomeDirectory()
        let app = environment["REMOTE_MAC_APP"] ?? appPath(home: home)
        let files = FileManager.default
        let plan = Uninstall.plan(
            home: home, app: app,
            exists: { files.fileExists(atPath: $0) || (try? files.destinationOfSymbolicLink(atPath: $0)) != nil },
            linkTarget: { try? files.destinationOfSymbolicLink(atPath: $0) },
            hasInstallerBlock: { (try? String(contentsOfFile: $0, encoding: .utf8))?.contains(Uninstall.marker) == true })

        print("This removes Remote Mac from this Mac:")
        plan.forEach { print("  - " + $0.summary) }
        print("Files go to the Trash; the keychain entries and permissions cannot be brought back.")
        if !yes {
            guard isatty(STDIN_FILENO) == 1 else { fail("Add --yes to remove Remote Mac without being asked", Exit.usage) }
            print("Remove Remote Mac? [y/N] ", terminator: "")
            fflush(stdout)
            guard let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased(), answer == "y" || answer == "yes" else {
                print("Nothing was removed.")
                exit(Exit.ok)
            }
        }

        // Lets a test run in a scratch home leave this Mac's running app, settings, keychain and permissions alone.
        let leaveSystem = environment["REMOTE_MAC_UNINSTALL_FILES_ONLY"] == "1"
        if !leaveSystem { quitApp() }
        var failures = 0
        for step in plan {
            if leaveSystem, [.preferences, .keychain, .permissions, .homebrew].contains(step) { continue }
            if let problem = perform(step) {
                failures += 1
                print("! " + step.summary + ": " + problem)
            } else {
                print("✓ " + step.summary)
            }
        }
        if failures > 0 {
            fail("\(failures) step\(failures == 1 ? "" : "s") did not finish; see above", Exit.refused)
        }
        print("Remote Mac is removed. Open a new terminal so the shell forgets the command.")
        exit(Exit.ok)
    }

    /// The app this command lives in, else the usual places.
    static func appPath(home: String) -> String {
        if let executable = Bundle.main.executableURL?.resolvingSymlinksInPath().path,
           let range = executable.range(of: ".app/Contents/MacOS/") {
            return String(executable[..<range.lowerBound]) + ".app"
        }
        let candidates = ["/Applications/Remote Mac.app", "\(home)/Applications/Remote Mac.app"]
        return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? candidates[0]
    }

    /// Asks the app to quit and waits for its control socket to go quiet.
    static func quitApp() {
        guard (try? ControlClient()) != nil else { return }
        _ = command("/usr/bin/osascript", ["-e", "tell application id \"\(Uninstall.bundleID)\" to quit"])
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, (try? ControlClient()) != nil { usleep(200_000) }
    }

    /// Runs one step; a sentence when it did not work.
    static func perform(_ step: Uninstall.Step) -> String? {
        let files = FileManager.default
        switch step {
        case .link(let path):
            do { try files.removeItem(atPath: path) } catch { return error.localizedDescription }
        case .trash(let path):
            do { try files.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) } catch { return error.localizedDescription }
        case .app(let path):
            // macOS often keeps a terminal from moving apps out of /Applications; Finder is allowed to.
            if (try? files.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)) == nil {
                let script = "tell application \"Finder\" to delete POSIX file \"\(path.replacingOccurrences(of: "\"", with: "\\\""))\""
                guard command("/usr/bin/osascript", ["-e", script]) == 0, !files.fileExists(atPath: path) else {
                    return "macOS did not allow it. Drag it to the Trash in Finder"
                }
            }
        case .preferences:
            for domain in Uninstall.preferenceDomains { _ = command("/usr/bin/defaults", ["delete", domain]) }
        case .keychain:
            for service in Uninstall.keychainServices {
                // One entry per call; stop when none is left.
                for _ in 0..<50 where command("/usr/bin/security", ["delete-generic-password", "-s", service]) == 0 {}
            }
        case .permissions:
            for service in ["ScreenCapture", "Accessibility"] {
                guard command("/usr/bin/tccutil", ["reset", service, Uninstall.bundleID]) == 0 else { return "tccutil refused \(service)" }
            }
        case .shellBlock(let path):
            guard let text = try? String(contentsOfFile: path, encoding: .utf8),
                  let cleaned = Uninstall.removingInstallerBlock(from: text) else { return "couldn't read it" }
            do { try cleaned.write(toFile: path, atomically: true, encoding: .utf8) } catch { return error.localizedDescription }
        case .homebrew:
            let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { files.isExecutableFile(atPath: $0) }
            guard let brew, command(brew, ["uninstall", "--cask", "remote-mac"], quiet: false) == 0 else {
                return "run it yourself: brew uninstall --cask remote-mac"
            }
        }
        return nil
    }

    /// Runs a tool and returns its exit status; its output is hidden unless asked for.
    @discardableResult
    static func command(_ path: String, _ arguments: [String], quiet: Bool = true) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        if quiet {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
