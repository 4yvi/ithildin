import Testing
@testable import PixelCore

/// The percentage is right of the bar and text is above it. The pixels end in the block that comes next.
@Test func thePixelsStayAtTheBarAndEndInTheNextBlock() throws {
    let count = 24, half = BlockGathering.size / 2
    for lit in 0..<count {
        let gathering = try #require(BlockGathering(lit: lit, count: count)), block = Double(lit) * BlockGathering.step
        // Also where there is little room left, they do not set out from one column.
        #expect(gathering.pixels.count == 16 && Set(gathering.pixels.map(\.x)).count == 16)
        for pixel in gathering.pixels {
            for step in 0..<50 {
                let place = gathering.place(of: pixel, at: Double(step) / 50 * BlockGathering.period)
                #expect(place.x - half >= block && place.x + half <= BlockGathering.width(count) && abs(place.y) + half <= BlockGathering.reach)
            }
            let end = gathering.place(of: pixel, at: (1 - pixel.phase) * BlockGathering.period - 1e-6)
            #expect(end.x + half <= block + BlockGathering.block && abs(end.y) < 0.01)
        }
    }
    #expect(BlockGathering(lit: count, count: count) == nil)
}
