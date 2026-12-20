import Testing
@testable import RemoteClientCore

@Test func theNoticeSaysHowLongTheJobTook() {
    #expect(WorkNotice.text(seconds: 754) == "Mac'teki yoğun iş bitti. 12 dk sürdü.")
    #expect(WorkNotice.text(seconds: 50) == "Mac'teki yoğun iş bitti. 50 sn sürdü.")
}
