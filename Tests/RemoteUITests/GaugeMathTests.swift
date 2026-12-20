import Testing
@testable import RemoteUI

@Test func progressIsValueOverTargetClampedToUnitRange() {
    #expect(GaugeMath.progress(value: 30, target: 60) == 0.5)
    #expect(GaugeMath.progress(value: 90, target: 60) == 1)
    #expect(GaugeMath.progress(value: -5, target: 60) == 0)
}

@Test func progressWithoutUsableTargetIsZero() {
    #expect(GaugeMath.progress(value: 10, target: 0) == 0)
    #expect(GaugeMath.progress(value: .nan, target: 60) == 0)
}

@Test func litTicksRoundToNearestTick() {
    #expect(GaugeMath.litTicks(progress: 0.5, total: 40) == 20)
    #expect(GaugeMath.litTicks(progress: 0.01, total: 40) == 0)
    #expect(GaugeMath.litTicks(progress: 1, total: 40) == 40)
}
