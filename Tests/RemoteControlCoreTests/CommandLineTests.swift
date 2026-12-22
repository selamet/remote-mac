import Testing
@testable import RemoteControlCore

@Suite struct CommandLineTests {
    @Test func noCommandOpensTheScreen() throws {
        #expect(try CLIParser.parse([]) == CLIInvocation(action: .screen))
    }

    @Test(arguments: [
        ("start", ControlCommand.start), ("stop", .stop), ("status", .status), ("devices", .status),
        ("disconnect", .disconnect), ("new-key", .newKey), ("permissions", .permissions),
    ])
    func eachCommandSendsItsRequest(word: String, command: ControlCommand) throws {
        #expect(try CLIParser.parse([word]).action == .request(ControlRequest(command)))
    }

    @Test func allowAndDenyTakeAnOptionalId() throws {
        #expect(try CLIParser.parse(["allow"]).action == .request(ControlRequest(.allow)))
        #expect(try CLIParser.parse(["deny", "3fa2"]).action == .request(ControlRequest(.deny, argument: "3fa2")))
        #expect(throws: CLIUsageError.self) { try CLIParser.parse(["allow", "a", "b"]) }
    }

    @Test func forgetKeepsANameWithSpacesWhole() throws {
        #expect(try CLIParser.parse(["forget", "Selamet's", "iPad"]).action
            == .request(ControlRequest(.forget, argument: "Selamet's iPad")))
        #expect(throws: CLIUsageError.self) { try CLIParser.parse(["forget"]) }
    }

    @Test func optionsGoAnywhere() throws {
        #expect(try CLIParser.parse(["--json", "status"]) == CLIInvocation(action: .request(ControlRequest(.status)), json: true))
        #expect(try CLIParser.parse(["new-key", "--yes"]).yes)
        #expect(try CLIParser.parse(["uninstall", "--yes"]) == CLIInvocation(action: .uninstall, yes: true))
        #expect(try CLIParser.parse(["update"]).action == .update(check: false))
        #expect(try CLIParser.parse(["update", "--check"]).action == .update(check: true))
        #expect(throws: CLIUsageError.self) { try CLIParser.parse(["update", "now"]) }
        #expect(throws: CLIUsageError.self) { try CLIParser.parse(["uninstall", "now"]) }
        #expect(try CLIParser.parse(["status", "--help"]).action == .help)
        #expect(try CLIParser.parse(["--version"]).action == .version)
    }

    @Test func mistakesAreUsageErrors() {
        #expect(throws: CLIUsageError("Unknown command shar")) { try CLIParser.parse(["shar"]) }
        #expect(throws: CLIUsageError("Unknown option --jsn")) { try CLIParser.parse(["status", "--jsn"]) }
        #expect(throws: CLIUsageError("stop takes no argument")) { try CLIParser.parse(["stop", "now"]) }
    }

    @Test func devicesIsToldApartFromStatus() {
        #expect(CLIParser.listsDevices(["--json", "devices"]))
        #expect(!CLIParser.listsDevices(["status"]))
    }
}
