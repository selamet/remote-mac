import Foundation
import Testing
@testable import RemoteControlCore

@Suite struct CompletionsTests {
    @Test func everyCompletedCommandIsOneTheParserTakesAndHelpShows() throws {
        for (name, _) in Completions.commands {
            let arguments: [String] = switch name {
            case "completion": [name, "zsh"]
            case "forget": [name, "iPad"]
            default: [name]
            }
            #expect((try? CLIParser.parse(arguments)) != nil, "\(name) does not parse")
            #expect(CLIParser.usage.contains("  \(name)"), "\(name) is missing from help")
        }
    }

    @Test(arguments: Shell.allCases)
    func everyScriptOffersEveryCommandAndAsksTheAppForDevices(shell: Shell) {
        let script = Completions.script(for: shell)
        for (name, _) in Completions.commands { #expect(script.contains(name)) }
        #expect(script.contains("remote-mac __complete"))
        for topic in CompletionTopic.allCases { #expect(script.contains(topic.rawValue)) }
    }

    @Test func zshDescriptionsWithColonsAreEscaped() {
        #expect(!Completions.script(for: .zsh).contains("'new-key:Make a new pairing key:"))
    }

    @Test func candidatesAreValueTabDescription() {
        let status = HostSnapshot(
            version: "1", sharing: true, screenRecording: true, accessibility: true, listening: true,
            pending: [.init(id: "0123456789", device: "iPad", code: "0421"), .init(id: "intro-abcdef", device: "Ayşe (a@b.c)", code: "")],
            trusted: [.init(id: "aa", name: "Selamet's\tiPhone", added: Date())])
        #expect(Completions.candidates(.devices, from: status) == ["Selamet's iPhone\ttrusted device"])
        #expect(Completions.candidates(.pending, from: status) == ["01234567\tiPad, code 0421", "intro-ab\tAyşe (a@b.c)"])
    }

    @Test func completionNeedsAKnownShell() throws {
        #expect(try CLIParser.parse(["completion", "fish"]).action == .completion(.fish))
        #expect(throws: CLIUsageError.self) { try CLIParser.parse(["completion", "tcsh"]) }
        #expect(try CLIParser.parse(["__complete", "pending"]).action == .complete(.pending))
    }
}
