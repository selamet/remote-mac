import Foundation
import Testing
@testable import RemoteKit

@Test func framerReassemblesSplitAndCoalescedChunks() throws {
    let a = MessageFramer.frame(Data([1, 2, 3])), b = MessageFramer.frame(Data([9]))
    var f = MessageFramer(); let all = a + b
    #expect(try f.append(all.prefix(2)).isEmpty)
    #expect(try f.append(all.dropFirst(2)) == [Data([1, 2, 3]), Data([9])])
}

@Test func framerRejectsOversizedLengthWithoutBuffering() {
    var f = MessageFramer()
    #expect(throws: WireError.invalid("length")) { try f.append(Data([0xFF, 0xFF, 0xFF, 0xFF])) }
}

@Test func framerAcceptsMaximumLengthHeader() throws {
    var f = MessageFramer()
    var w = ByteWriter(); w.u32(UInt32(MessageFramer.maxLength))
    #expect(try f.append(w.data).isEmpty)
}
