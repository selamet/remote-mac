import Foundation
import Testing
@testable import RemoteControlCore

@Suite struct UninstallTests {
    let home = "/Users/ayse"
    let app = "/Applications/Remote Mac.app"

    @Test func theZshBlockComesOutAndEverythingElseStays() {
        let before = """
        export EDITOR=vim
        fpath=("/Users/ayse/.local/share/zsh/site-functions" $fpath)

        # Added by the Remote Mac installer
        fpath=("/Applications/Remote Mac.app/Contents/Resources/completions" $fpath)
        autoload -Uz compinit && compinit -i
        alias ll='ls -l'

        """
        let after = Uninstall.removingInstallerBlock(from: before)
        #expect(after == """
        export EDITOR=vim
        fpath=("/Users/ayse/.local/share/zsh/site-functions" $fpath)
        alias ll='ls -l'

        """)
    }

    @Test func theBashBlockWithItsPathLineComesOut() {
        let before = "source ~/.profile\n\n# Added by the Remote Mac installer\nexport PATH=\"/Users/ayse/.local/bin:$PATH\"\ncommand -v remote-mac >/dev/null && eval \"$(remote-mac completion bash)\"\n"
        #expect(Uninstall.removingInstallerBlock(from: before) == "source ~/.profile\n")
    }

    @Test func aFileWithoutTheBlockIsLeftAlone() {
        #expect(Uninstall.removingInstallerBlock(from: "export A=1\n") == nil)
    }

    @Test func linesThatAreNotOursStopTheBlock() {
        let before = "# Added by the Remote Mac installer\nexport PATH=\"/Users/ayse/.local/bin:$PATH\"\nexport PATH=\"/opt/other:$PATH\"\n"
        #expect(Uninstall.removingInstallerBlock(from: before) == "export PATH=\"/opt/other:$PATH\"\n")
    }

    @Test func thePlanListsOnlyWhatIsThere() {
        let present: Set<String> = [
            app, "\(home)/.local/bin/remote-mac", "\(home)/Library/Application Support/RemoteMac",
            "\(home)/Library/Caches/com.selametsamli.remotemac", "\(home)/.zshrc",
        ]
        let plan = Uninstall.plan(home: home, app: app, exists: { present.contains($0) },
                                  linkTarget: { $0.hasSuffix("/remote-mac") ? "\(app)/Contents/MacOS/remote-mac" : nil },
                                  hasInstallerBlock: { $0.hasSuffix(".zshrc") })
        #expect(plan.contains(.trash("\(home)/Library/Application Support/RemoteMac")))
        #expect(plan.contains(.app(app)))
        #expect(plan.contains(.link("\(home)/.local/bin/remote-mac")))
        #expect(plan.contains(.shellBlock("\(home)/.zshrc")))
        #expect(!plan.contains(.shellBlock("\(home)/.bash_profile")))
        #expect(!plan.contains(.trash("\(home)/Library/HTTPStorages/com.selametsamli.remotemac")))
        #expect(plan.contains(.keychain) && plan.contains(.permissions) && plan.contains(.preferences))
        // The app goes last but one, so a failure there leaves the rest done; permissions are reset at the end.
        #expect(plan.last == .permissions)
    }

    @Test func aLinkToSomethingElseIsNotOurs() {
        let plan = Uninstall.plan(home: home, app: app, exists: { $0 == "/usr/local/bin/remote-mac" },
                                  linkTarget: { _ in "/opt/other/remote-mac" }, hasInstallerBlock: { _ in false })
        #expect(!plan.contains(.link("/usr/local/bin/remote-mac")))
    }

    @Test func aHomebrewInstallIsLeftToHomebrew() {
        let present: Set<String> = [app, "/opt/homebrew/Caskroom/remote-mac", "/opt/homebrew/bin/remote-mac"]
        let plan = Uninstall.plan(home: home, app: app, exists: { present.contains($0) },
                                  linkTarget: { _ in "\(app)/Contents/MacOS/remote-mac" }, hasInstallerBlock: { _ in false })
        #expect(plan.contains(.homebrew))
        #expect(!plan.contains(.app(app)) && !plan.contains(.link("/opt/homebrew/bin/remote-mac")))
    }

    @Test func everyStepSaysWhatItDoes() {
        let steps: [Uninstall.Step] = [.app(app), .link("/usr/local/bin/remote-mac"), .trash("/x"), .preferences, .keychain, .permissions, .shellBlock("/y"), .homebrew]
        #expect(steps.allSatisfy { !$0.summary.isEmpty })
    }
}
