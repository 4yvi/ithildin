// Prints Sources/PixelCore/LetterData.swift: where the squares of the letters A to Z of the font Handjet are.
// Usage: swift Tools/letters.swift path/to/Handjet.ttf > Sources/PixelCore/LetterData.swift
import CoreText
import Foundation

func tag(_ name: String) -> NSNumber { NSNumber(value: name.utf8.reduce(UInt32(0)) { $0 << 8 + UInt32($1) }) }

let url = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let descriptor = (CTFontManagerCreateFontDescriptorsFromURL(url) as! [CTFontDescriptor])[0]
let look = [kCTFontVariationAttribute: [tag("wght"): 700, tag("ELGR"): 1, tag("ELSH"): 2]] as CFDictionary
/// The grid has 17 steps in the size of the font. With 34 units half a step is 1.
let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(descriptor, look), 34, nil)

print("""
// Made by Tools/letters.swift, do not edit. The letters of Handjet at weight 700, element grid 1 and element shape 2,
// SIL Open Font License 1.1, Copyright 2018 The Handjet Project Authors.
// Every line: letter, width in half steps of the grid, then the rows from the top, one step each. A bit of a hexadecimal row
// is a square: the lowest one begins 0.6 of a half step before the letter, every next one a half step further.
enum LetterData {
    static let text = \"\"\"
""")
for letter in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".utf16 {
    var letter = letter, glyph = CGGlyph(), advance = CGSize.zero, squares = Set<[Int]>(), rows: [Int: Int] = [:], corner: CGPoint?
    CTFontGetGlyphsForCharacters(font, &letter, &glyph, 1)
    CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
    // Every square is drawn in four pieces that begin at one point of it.
    CTFontCreatePathForGlyph(font, glyph, nil)!.applyWithBlock { element in
        if element.pointee.type == .moveToPoint { corner = element.pointee.points[0] }
        if let corner { squares.insert([Int((corner.x + 0.6).rounded()), Int(((19.4 - corner.y) / 2).rounded())]) }
    }
    for square in squares { rows[square[1], default: 0] |= 1 << square[0] }
    let masks = (0...rows.keys.max()!).map { String(rows[$0] ?? 0, radix: 16) }
    print("    \(String(UnicodeScalar(letter)!)) \(Int(advance.width.rounded())) \(masks.joined(separator: ","))")
}
print("    \"\"\"\n}")
