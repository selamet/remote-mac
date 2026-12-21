import CoreGraphics
import Testing
@testable import RemoteClientCore

@Test func draggingMovesTheHandleByTheSameShareOfTheRoom() {
    #expect(HandlePosition.dragged(from: 1, by: -150, room: 600) == 0.75)
    #expect(HandlePosition.dragged(from: 0.5, by: 60, room: 600) == 0.6)
}

@Test func theHandleStopsAtTheEdges() {
    #expect(HandlePosition.dragged(from: 0.9, by: 500, room: 600) == 1)
    #expect(HandlePosition.dragged(from: 0.1, by: -500, room: 600) == 0)
}

@Test func withNoRoomToMoveTheHandleStaysWhereItIs() {
    #expect(HandlePosition.dragged(from: 0.4, by: 80, room: 0) == 0.4)
    #expect(HandlePosition.dragged(from: 0.4, by: 80, room: -20) == 0.4)
}

@Test func aStoredPositionThatMakesNoSenseIsBroughtBackInside() {
    #expect(HandlePosition.dragged(from: 7, by: 0, room: 600) == 1)
    #expect(HandlePosition.dragged(from: -.infinity, by: 0, room: 600) == 0)
    #expect(HandlePosition.dragged(from: .nan, by: 0, room: 600) == 1)
}
