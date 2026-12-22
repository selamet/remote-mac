import Darwin
import Foundation
import RemoteControlCore

/// `remote-mac update`: compares the installed app with the site's newest release and installs it the way the
/// app was installed, Homebrew or the install script.
enum Updater {
    static func run(checkOnly: Bool) -> Never {
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        let app = ProcessInfo.processInfo.environment["REMOTE_MAC_APP"] ?? Uninstaller.appPath(home: home)
        let installed = version(of: app)
        let release: Release
        do { release = try wait { try await Release.latest() } } catch {
            fail("Couldn't reach remotemac.selamet.dev to look for a new version", Exit.refused)
        }
        guard release.isUpdate(for: installed) else {
            print("Remote Mac \(installed ?? release.version) is up to date.")
            exit(Exit.ok)
        }
        print("Remote Mac \(release.version) is out; this Mac has \(installed ?? "an unknown version").")
        if checkOnly {
            print("Install it with: remote-mac update")
            exit(Exit.ok)
        }
        let homebrew = ["/opt/homebrew/Caskroom/remote-mac", "/usr/local/Caskroom/remote-mac"].contains(where: FileManager.default.fileExists)
        let status = homebrew ? upgradeWithHomebrew() : runInstaller(app: app, home: home)
        guard status == 0 else { fail("The update did not finish; Remote Mac \(installed ?? "") is still installed", Exit.refused) }
        exit(Exit.ok)
    }

    static func version(of app: String) -> String? {
        (NSDictionary(contentsOfFile: app + "/Contents/Info.plist")?["CFBundleShortVersionString"]) as? String
    }

    static func upgradeWithHomebrew() -> Int32 {
        guard let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: FileManager.default.isExecutableFile) else {
            print("Installed with Homebrew; run: brew upgrade --cask remote-mac")
            return 1
        }
        return Uninstaller.command(brew, ["upgrade", "--cask", "remote-mac"], quiet: false)
    }

    /// The same script the site offers, which checks the image's notarization and signature, quits the running
    /// app and starts it again. It keeps the app's folder and the command's link where they are now, and leaves
    /// the shell's startup files alone.
    static func runInstaller(app: String, home: String) -> Int32 {
        let script: Data
        do {
            script = try wait {
                let (data, response) = try await URLSession.shared.data(from: URL(string: "https://remotemac.selamet.dev/install.sh")!)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                return data
            }
        } catch {
            print("Couldn't download the installer.")
            return 1
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("remote-mac-install-\(UUID().uuidString).sh")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? script.write(to: file)) != nil else { return 1 }
        var environment = ProcessInfo.processInfo.environment
        environment["REMOTE_MAC_APP_DIR"] = (app as NSString).deletingLastPathComponent
        environment["REMOTE_MAC_NO_MODIFY_RC"] = "1"
        for directory in ["/usr/local/bin", "\(home)/.local/bin"] {
            if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: directory + "/remote-mac"), target.contains("Remote Mac.app/") {
                environment["REMOTE_MAC_BIN_DIR"] = directory
                break
            }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [file.path]
        process.environment = environment
        guard (try? process.run()) != nil else { return 1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Runs async work from this plain command-line program and waits for it.
    static func wait<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) throws -> T {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Result<T, Error>?
        Task {
            do { result = .success(try await work()) } catch { result = .failure(error) }
            done.signal()
        }
        done.wait()
        return try result!.get()
    }
}
