import AppKit
import IthildinKit
import RecorderCore
import SwiftUI

/// Gives the blocks of a text their letters and distances. May be called on any thread.
struct ReaderStyle {
    private static let size = 14.0, indent = 20.0
    private static let ink = color(RGBA(hex: 0xe6e6ea)), bright = color(RGBA(hex: 0xf0f0f2)), dim = color(RGBA(hex: 0x9a9aa4))
    private static let paper = NSColor(white: 1, alpha: 0.07), line = NSColor(white: 1, alpha: 0.16)

    private static func color(_ color: RGBA) -> NSColor { NSColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: color.a) }

    /// The owner and everybody else.
    private static let voices: [Speaker: NSColor] = [.me: color(Palette.blue), .others: color(Palette.teal)]

    private let result = NSMutableAttributedString()
    private var fonts: [String: NSFont] = [:]
    /// Measuring thousands of points one by one would take seconds.
    private var hanging: [String: NSParagraphStyle] = [:]

    private init() {}

    static func text(_ blocks: [Markdown.Block]) -> NSAttributedString {
        var style = ReaderStyle()
        for (index, block) in blocks.enumerated() {
            // The end of a line belongs to the line.
            if index > 0, style.result.length > 0 {
                style.result.append(NSAttributedString(string: "\n", attributes: style.result.attributes(at: style.result.length - 1, effectiveRange: nil)))
            }
            style.add(block)
        }
        return style.result
    }

    private mutating func add(_ block: Markdown.Block) {
        switch block {
        case .heading(let level, let runs):
            let size = [20.0, 16, 14.5][min(level, 3) - 1]
            add(runs, size: size, weight: .semibold, color: Self.bright, Self.paragraph(before: level == 1 ? 0 : 14, after: level == 1 ? 10 : 5))
        case .paragraph(let runs): add(runs, body)
        case .item(let level, let marker, let runs):
            let sign = switch marker {
            case .bullet: "•  "
            case .number(let number): number + " "
            case .check(let isDone): isDone ? "☑  " : "☐  "
            }
            let place = hanging(sign, level)
            add([Markdown.Run(sign)], color: Self.dim, place)
            add(runs, place)
        case .code(let text): add([Markdown.Run(text.isEmpty ? " " : text, .code)], size: Self.size, boxed)
        case .rule: add([Markdown.Run("\u{A0}")], size: 4, ruled)
        case .phrase(let time, let speaker, let name, let text):
            add([Markdown.Run(time + "  ")], size: 12, color: Self.dim, caption)
            add([Markdown.Run(name + "\n")], size: 12, weight: .semibold, color: Self.voices[speaker] ?? Self.ink, caption)
            add([Markdown.Run(text.isEmpty ? " " : text)], body)
        }
    }

    private mutating func add(
        _ runs: [Markdown.Run], size: Double = ReaderStyle.size, weight: NSFont.Weight = .regular, color: NSColor = ReaderStyle.ink, _ paragraph: NSParagraphStyle
    ) {
        for run in runs {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font(size, weight, run.style), .foregroundColor: color, .paragraphStyle: paragraph
            ]
            // A box has the colour already.
            if run.style.contains(.code) && paragraph !== boxed { attributes[.backgroundColor] = Self.paper }
            result.append(NSAttributedString(string: run.text, attributes: attributes))
        }
    }

    // MARK: - Letters

    private mutating func font(_ size: Double, _ weight: NSFont.Weight, _ style: Markdown.Style) -> NSFont {
        let key = "\(size) \(weight.rawValue) \(style.rawValue)"
        if let font = fonts[key] { return font }
        let weight = style.contains(.bold) ? .semibold : weight
        var font = style.contains(.code) ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: weight) : .monospacedDigitSystemFont(ofSize: size, weight: weight)
        if style.contains(.italic) { font = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic)), size: font.pointSize) ?? font }
        fonts[key] = font
        return font
    }

    // MARK: - Distances

    private static func paragraph(before: Double = 0, after: Double = 8, _ edit: (NSMutableParagraphStyle) -> Void = { _ in }) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        (style.lineSpacing, style.paragraphSpacingBefore, style.paragraphSpacing) = (4, before, after)
        edit(style)
        return style.copy() as? NSParagraphStyle ?? style
    }

    private let body = paragraph(), caption = paragraph(before: 6, after: 1)

    private let boxed = paragraph {
        let box = NSTextBlock()
        box.backgroundColor = paper
        box.setWidth(10, type: .absoluteValueType, for: .padding)
        box.setWidth(8, type: .absoluteValueType, for: .margin, edge: .maxY)
        $0.textBlocks = [box]
    }

    private let ruled = paragraph(after: 0) {
        let box = NSTextBlock()
        box.setBorderColor(line)
        box.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
        box.setWidth(12, type: .absoluteValueType, for: .margin, edge: .minY)
        $0.textBlocks = [box]
    }

    private mutating func hanging(_ sign: String, _ level: Int) -> NSParagraphStyle {
        let key = "\(level) \(sign)"
        if let style = hanging[key] { return style }
        let width = NSAttributedString(string: sign, attributes: [.font: font(Self.size, .regular, [])]).size().width
        let style = Self.paragraph(after: 5) {
            $0.firstLineHeadIndent = Double(level) * Self.indent
            $0.headIndent = Double(level) * Self.indent + width
        }
        hanging[key] = style
        return style
    }
}

/// Shows the text and lets it be selected, nothing else: no links, no guesses about dates and addresses.
final class ReaderTextView: NSTextView {
    /// Longer lines are hard to follow.
    private static let widest = 660.0, margin = 24.0

    static func make() -> ReaderTextView {
        // The older layout: the search bar and the boxes work with it, and it lays out only what is seen.
        let view = ReaderTextView(usingTextLayoutManager: false)
        view.layoutManager?.allowsNonContiguousLayout = true
        (view.isEditable, view.isSelectable, view.drawsBackground, view.allowsUndo) = (false, true, false, false)
        (view.isAutomaticLinkDetectionEnabled, view.isAutomaticDataDetectionEnabled) = (false, false)
        (view.isContinuousSpellCheckingEnabled, view.isGrammarCheckingEnabled) = (false, false)
        view.writingToolsBehavior = .none
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        (view.isVerticallyResizable, view.isHorizontallyResizable, view.autoresizingMask) = (true, false, [.width])
        view.maxSize = CGSize(width: Double.greatestFiniteMagnitude, height: Double.greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.lineFragmentPadding = 0
        view.selectedTextAttributes = [.backgroundColor: NSColor(white: 1, alpha: 0.22)]
        return view
    }

    /// White letters would be lost on the paper of another program.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func setFrameSize(_ size: NSSize) {
        let inset = CGSize(width: max(Self.margin, ((size.width - Self.widest) / 2).rounded()), height: 20)
        if inset != textContainerInset { textContainerInset = inset }
        // For a new width the system keeps the first line in sight, but not the margin above it.
        let isAtTop = visibleRect.minY <= 0
        super.setFrameSize(size)
        if isAtTop && visibleRect.minY > 0 { scroll(.zero) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? ReaderWindow)?.received(self)
    }

    override func cancelOperation(_ sender: Any?) { window?.cancelOperation(sender) }

    /// The first letter that can be seen.
    var place: Int {
        get {
            guard let layoutManager, let textContainer else { return 0 }
            let point = CGPoint(x: 0, y: max(0, visibleRect.minY - textContainerOrigin.y))
            return layoutManager.characterIndexForGlyph(at: layoutManager.glyphIndex(for: point, in: textContainer))
        }
        set {
            guard let layoutManager, let textContainer, newValue > 0, newValue < string.utf16.count else { return scroll(.zero) }
            let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: newValue, length: 1), actualCharacterRange: nil)
            // The first jump lands where the letter is guessed to be. Looking there gives the lines around it their true height.
            for _ in 0..<5 {
                scroll(CGPoint(x: 0, y: layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer).minY + textContainerOrigin.y))
                let there = place
                if there <= newValue && newValue - there < 200 { break }
            }
        }
    }
}

struct ReaderText: NSViewRepresentable {
    var page: ReaderModel.Page
    var name: String

    /// Remembers where each of the two texts has been left.
    @MainActor
    final class Coordinator {
        var shown: NSAttributedString?
        var places: [ObjectIdentifier: Int] = [:]
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        // Growing from nothing would leave the text a little beside its place.
        let frame = CGRect(x: 0, y: 0, width: 600, height: 400), scroll = NSScrollView(frame: frame), text = ReaderTextView.make()
        text.frame = frame
        (scroll.drawsBackground, scroll.hasVerticalScroller, scroll.borderType) = (false, true, .noBorder)
        scroll.documentView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? ReaderTextView else { return }
        view.setAccessibilityLabel(name)
        let coordinator = context.coordinator
        if coordinator.shown === page.text { return }
        if let shown = coordinator.shown { coordinator.places[ObjectIdentifier(shown)] = view.place }
        coordinator.shown = page.text
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.textStorage?.setAttributedString(page.text)
        view.place = coordinator.places[ObjectIdentifier(page.text)] ?? 0
    }
}
