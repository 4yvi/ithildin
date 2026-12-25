import Foundation
import IthildinKit

/// A small picture of every way to draw a day, for the settings: rectangles in a box of 160 by 58.
public enum Thumbnails {
    public struct Block: Equatable, Sendable {
        public var x, y, width, height: Double
        public var color: RGBA

        init(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ color: RGBA) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.color = color
        }
    }

    public static let width = 160.0, height = 58.0

    private static let blue = Palette.blue, teal = Palette.teal, red = Palette.red
    private static let text = RGBA(hex: 0xdddddd), past = RGBA(hex: 0x5b5b66), ground = RGBA(hex: 0x4b4b56), window = RGBA(hex: 0xffe2a0)

    public static func blocks(_ style: CalendarStyle) -> [Block] {
        switch style {
        case .list: list
        case .road: road
        case .board: board
        case .tape: tape
        case .radio: radio
        case .sound: sound
        case .city: city
        case .space: space
        }
    }

    private static let list = [
        Block(20, 8, 1, 42, RGBA(hex: 0x3b3b45)), Block(17, 10, 8, 8, past), Block(34, 12, 50, 4, past),
        Block(17, 25, 8, 8, blue), Block(34, 27, 80, 4, text), Block(17, 40, 8, 8, teal), Block(34, 42, 40, 4, text)
    ]

    private static let road = [
        Block(0, 46, 160, 2, ground), Block(14, 33, 18, 10, Palette.claude), Block(17, 42, 3, 4, Palette.claude),
        Block(26, 42, 3, 4, Palette.claude), Block(62, 14, 2, 32, Palette.grey), Block(62, 14, 36, 10, blue),
        Block(114, 14, 2, 32, Palette.grey), Block(114, 14, 30, 10, teal)
    ]

    private static let board: [Block] = [(60.0, red), (44, blue), (52, teal)].enumerated().flatMap { index, row -> [Block] in
        let y = Double(8 + index * 15)
        return [
            Block(14, y, 132, 12, RGBA(hex: 0x1c1c22)), Block(18, y + 4, 16, 4, text), Block(42, y + 4, row.0, 4, text),
            Block(122, y + 4, 18, 4, row.1)
        ]
    }

    private static let tape = [
        Block(8, 14, 40, 24, RGBA(hex: 0x17171b)), Block(14, 17, 26, 18, RGBA(hex: 0x44444e)), Block(56, 17, 44, 18, blue),
        Block(112, 17, 34, 18, teal), Block(48, 8, 2, 32, red), Block(8, 46, 144, 6, RGBA(hex: 0x17171b)),
        Block(14, 47, 8, 4, RGBA(hex: 0x44444e)), Block(60, 47, 14, 4, blue), Block(110, 47, 10, 4, teal),
        Block(40, 45, 50, 8, RGBA(hex: 0xffffff, alpha: 48.0 / 255))
    ]

    private static let radio: [Block] = (0..<19).map { index in
        let isHour = index % 4 == 0
        return Block(Double(8 + index * 8), isHour ? 12 : 18, 1, isHour ? 14 : 8, isHour ? text : RGBA(hex: 0x66666f))
    } + [
        Block(14, 34, 24, 10, RGBA(hex: 0x44444e)), Block(58, 34, 30, 10, blue), Block(108, 34, 34, 10, teal), Block(79, 6, 2, 46, red)
    ]

    private static let sound: [Block] = (0..<36).map { index in
        let color: RGBA? = (5..<9).contains(index) ? past : (14..<21).contains(index) ? blue : (27..<33).contains(index) ? teal : nil
        let height = color == nil ? 4 : 10 + abs(sin(Double(index) * 2.3)) * 30
        return Block(Double(9 + index * 4), 29 - height / 2, 2.4, height, color ?? RGBA(hex: 0x33333b))
    } + [Block(52, 6, 2, 46, red)]

    private static let city: [Block] = [
        Block(0, 48, 160, 2, ground), Block(6, 34, 14, 14, RGBA(hex: 0x17171c)), Block(24, 22, 20, 26, RGBA(hex: 0x33333b)),
        Block(50, 30, 12, 18, RGBA(hex: 0x17171c)), Block(68, 10, 26, 38, blue), Block(108, 20, 22, 28, teal),
        Block(136, 32, 16, 16, RGBA(hex: 0x17171c))
    ] + windows + [Block(54, 40, 10, 6, Palette.claude)]

    private static let windows: [Block] = (0..<9).map { index in
        let column = index / 3, row = index % 3
        return Block(Double(72 + column * 7), Double(15 + row * 9), 4, 4, window)
    }

    private static let space: [Block] = (0..<18).map { index in
        Block(Double(6 + index * 9), 29 + 10 * sin(Double(index) / 2.2), 2.4, 2.4, RGBA(hex: 0x66666f))
    } + [
        Block(26, 26, 12, 12, past), Block(24, 28, 16, 8, past), Block(78, 14, 18, 18, blue), Block(75, 17, 24, 12, blue),
        Block(126, 32, 14, 14, teal), Block(54, 34, 11, 5, RGBA(hex: 0xe8e8ee)), Block(51, 35, 3, 3, Palette.yellow)
    ]
}
