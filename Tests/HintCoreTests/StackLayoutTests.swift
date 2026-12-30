@testable import HintCore
import Testing

struct StackLayoutTests {
    private func arrange(_ available: Double, hovered: Int? = nil, pinned: Set<Int> = []) -> StackLayout {
        .arrange(heights: [200, 200, 200], folded: [50, 50, 50], available: available, hovered: hovered, pinned: pinned)
    }

    @Test func theOldOnesFoldFirst() {
        #expect(arrange(620).places.allSatisfy { !$0.isFolded })
        let layout = arrange(470)
        #expect(layout.places.map(\.isFolded) == [true, false, false] && layout.dropped.isEmpty)
        #expect(layout.places.map(\.y) == [0, 60, 270] && layout.height == 470)
        // Under the pointer it opens, and what is below gives way, but never the latest.
        #expect(arrange(470, hovered: 0).places.map(\.isFolded) == [false, true, false])
        let narrow = arrange(400, hovered: 0)
        #expect(narrow.places.map(\.isFolded) == [true, true, false] && narrow.dropped.isEmpty)
    }

    @Test func theOldestLeavesWhenNothingElseHelps() {
        #expect(arrange(270).dropped == [0])
        // Nobody has asked for this one, so it goes before the older ones.
        #expect(StackLayout.arrange(heights: [200, 200, 200], folded: [50, 50, 50], available: 110, minor: [2]).dropped == [2])
        // A pinned one stays, folded it is never.
        let pinned = arrange(420, pinned: [0])
        #expect(pinned.dropped == [1] && pinned.places.map(\.index) == [0, 2] && pinned.places.allSatisfy { !$0.isFolded })
        #expect(arrange(10, pinned: [0, 1]).dropped.isEmpty)
    }
}
