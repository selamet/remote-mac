import Testing
@testable import RemoteClientCore

@Test func theNoticeSaysHowLongTheJobTook() {
    #expect(WorkNotice.text(seconds: 754) == "The heavy job on your Mac is done. It took 12 min.")
    #expect(WorkNotice.text(seconds: 50) == "The heavy job on your Mac is done. It took 50 s.")
}
