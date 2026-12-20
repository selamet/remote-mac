import Testing
@testable import RemoteUI

@Test func matrixIsSquareWithAValidQRSide() throws {
    let m = try #require(QRMatrix(text: "remotemac://pair?n=mini.local&k=ABCD"))
    #expect(m.side >= 21); #expect((m.side - 17) % 4 == 0)
    #expect(m.modules.count == m.side * m.side)
}

@Test func matrixHasFinderPatternsInThreeCorners() throws {
    let m = try #require(QRMatrix(text: "hello"))
    for (ox, oy) in [(0, 0), (m.side - 7, 0), (0, m.side - 7)] {
        #expect((0..<7).allSatisfy { m[ox + $0, oy] })          // top edge of the 7x7 ring
        #expect(!m[ox + 1, oy + 1])                             // light gap
        #expect(m[ox + 3, oy + 3])                              // solid center
    }
    #expect(m.isFinder(0, 0)); #expect(m.isFinder(m.side - 1, 6)); #expect(!m.isFinder(m.side - 1, m.side - 1))
}

@Test func differentTextGivesDifferentModules() throws {
    #expect(try #require(QRMatrix(text: "a")).modules != (try #require(QRMatrix(text: "b"))).modules)
}
