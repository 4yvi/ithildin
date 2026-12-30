/// Where the cards of a stack stand. The oldest is at the top, the latest at the bottom.
public struct StackLayout: Equatable, Sendable {
    public struct Place: Equatable, Sendable {
        /// Of the card in the stack that was given.
        public var index: Int
        public var y, height: Double
        /// Only its question and its timer are seen.
        public var isFolded: Bool

        public init(index: Int, y: Double, height: Double, isFolded: Bool) {
            (self.index, self.y, self.height, self.isFolded) = (index, y, height, isFolded)
        }
    }

    public static let gap = 10.0

    public var places: [Place] = []
    /// There is no room for these even when they are folded. The oldest first.
    public var dropped: [Int] = []

    public init() {}

    public var height: Double { places.last.map { $0.y + $0.height } ?? 0 }

    /// Folds the old ones until everything fits, and then lets the oldest go. A pinned card and the latest always
    /// stay as they are. While the pointer is on a card, that one opens if there is room for it beside them, and those below
    /// it fold first: it must not move away.
    /// `minor` ones give way before all others, the latest too.
    public static func arrange(heights: [Double], folded: [Double], available: Double, hovered: Int? = nil, pinned: Set<Int> = [], minor: Set<Int> = []) -> StackLayout {
        var isFolded = [Bool](repeating: false, count: heights.count), left = Array(heights.indices)
        func height(_ index: Int) -> Double { isFolded[index] ? folded[index] : heights[index] }
        func isTooHigh() -> Bool { left.reduce(-gap) { $0 + height($1) + gap } > available }

        let order = hovered.map { Array(heights.indices.dropLast().dropFirst($0 + 1).reversed()) + Array(heights.indices.prefix($0)) + ($0 < heights.count - 1 ? [$0] : []) }
            ?? Array(heights.indices.dropLast())
        let first = heights.indices.filter { minor.contains($0) && $0 != hovered }
        for index in first + order.filter({ !first.contains($0) }) where !pinned.contains(index) {
            if !isTooHigh() { break }
            isFolded[index] = true
        }
        var layout = StackLayout()
        while isTooHigh(), let oldest = left.first(where: { first.contains($0) && !pinned.contains($0) })
            ?? left.first(where: { !pinned.contains($0) && $0 != hovered && $0 != heights.count - 1 }) {
            left.removeAll { $0 == oldest }
            layout.dropped.append(oldest)
        }
        var y = 0.0
        for index in left {
            layout.places.append(Place(index: index, y: y, height: height(index), isFolded: isFolded[index]))
            y += height(index) + gap
        }
        return layout
    }
}
