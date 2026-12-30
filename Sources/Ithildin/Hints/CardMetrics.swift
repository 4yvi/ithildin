import AppKit
import HintCore
import IthildinKit
import NotchCore

/// The sizes of the cards, from the mock-up.
enum CardMetrics {
    /// From the edges of the screen and from the menu bar.
    static let margin = 14.0, underBar = 13.0
    static let radius = 4.0, border = 1.0
    static let top = 12.0, side = 15.0, bottom = 27.0
    /// Before the text of a question and of a point, and after a question: there are the buttons.
    static let indent = 16.0, buttonRoom = 58.0
    static let button = 28.0, buttonTop = 6.0, buttonSide = 7.0
    static let timerHeight = 8.0, timerBottom = 11.0, dash = 6.0, dashGap = 3.0
    static let fadeSeconds = 0.25, moveSeconds = 0.3

    static let ground = RGBA(hex: 0x050706, alpha: 0.97), rim = RGBA(hex: 0xffffff, alpha: 0.12)
    static let text = RGBA(hex: 0xe2e2e6), example = RGBA(hex: 0xb4b4bd), source = RGBA(hex: 0x94949f), sign = RGBA(hex: 0x66c98c)

    static func width(screenWidth: Double) -> Double { min(420, max(300, (screenWidth / 2 - 323).rounded(.down))) }

    /// Where the stack may stand, in the coordinates of the screens.
    static func column(_ metrics: NotchMetrics) -> CGRect {
        let screen = metrics.screenFrame, width = width(screenWidth: screen.width), top = screen.maxY - metrics.barHeight - underBar
        return CGRect(x: screen.maxX - margin - width, y: screen.minY + margin, width: width, height: max(0, top - screen.minY - margin))
    }
}

extension NSColor {
    convenience init(_ color: RGBA) { self.init(srgbRed: color.r, green: color.g, blue: color.b, alpha: color.a) }
}

/// What all the cards have in common.
struct CardStyle: Equatable {
    var color = Palette.hint
    /// 0…3.
    var glow = 0
    var lifeSeconds = 60
    var lang = Lang.en
    var calendar = Calendar.current
    /// A recording runs: the owner wants to know that it is not touched.
    var isRecorded = false
    /// The shortcuts of the pin and of all the crosses at once.
    var pinKey, clearKey: String?

    @MainActor
    init(settings: Settings, services: Services) {
        (color, glow, lifeSeconds, lang) = (settings.hintColor, settings.hints.glow, settings.hints.lifeSeconds, settings.language)
        calendar = services.states.calendar
        if case .recording = services.recorder.phase { isRecorded = true }
        (pinKey, clearKey) = (settings.shortcuts[.pin]?.title, settings.shortcuts[.clear]?.title)
    }

    init(color: RGBA, glow: Int, lang: Lang) { (self.color, self.glow, self.lang) = (color, glow, lang) }
}

extension HintTrouble {
    func text(_ lang: Lang) -> String {
        switch self {
        case .noClaude: Phrase.noClaudeCode(lang)
        case .oldClaude: Phrase.oldClaudeCode(lang)
        case .needsLogin: Phrase.claudeNeedsLogin(lang)
        case .limit: Phrase.claudeAtLimit(lang)
        case .silent: Phrase.claudeIsSilent(lang)
        case .noSpeechModel(let percent): percent.map(Formatters(lang).bringingSpeechModel) ?? Phrase.noSpeechModel(lang)
        case .needsMicrophone: Phrase.noMicrophoneAccess(lang)
        case .needsCallAudio: Phrase.noCallAudioAccess(lang)
        case .speechIsBroken: Phrase.hintsSpeechBroken(lang)
        case .callIsLost: Phrase.hintsCallLost(lang)
        case .callEndedByOwner: Phrase.hintsCallEnded(lang)
        }
    }
}

/// The words of a card in their places. The same numbers say how high it is and where everything is painted.
struct CardText {
    private struct Piece {
        var string: NSAttributedString
        var frame: CGRect
    }

    private var pieces: [Piece] = []
    private(set) var height = 0.0, foldedHeight = 0.0
    private(set) var spoken = ""

    /// The words of the card, and what the app adds to them.
    static func body(of card: HintCard, _ style: CardStyle) -> (body: CardBody, isWaiting: Bool) {
        let lang = style.lang
        var body = card.body
        switch card.status {
        case .waiting(let wait):
            body.source = switch wait {
            case .starting: Phrase.startingClaude(lang)
            case .thinking: Phrase.thinking(lang)
            case .searching(let folder): Formatters(lang).searching(folder)
            case .deeper: Phrase.searchingDeeper(lang)
            }
            return (body, true)
        case .writing:
            // The service may say where it has looked.
            if body.source.isEmpty { body.source = Phrase.thinking(lang) }
            return (body, true)
        case .done: break
        case .none:
            if body.lead.isEmpty { body.lead = Phrase.noAnswerFound(lang) }
            if body.source.isEmpty { body.source = Phrase.foldersChecked(lang) }
        case .limit(let end):
            body.lead = HintTrouble.limit(until: end).text(lang)
            body.points = (style.isRecorded ? [Phrase.recordingGoesOn(lang)] : []) + [Phrase.questionKept(lang)]
            body.source = end.map { Formatters(lang).limitEnds($0, calendar: style.calendar) } ?? ""
        case .trouble(let trouble): body.lead = trouble.text(lang)
        }
        return (body, false)
    }

    init(_ card: HintCard, _ style: CardStyle, width: Double) {
        let (body, isWaiting) = Self.body(of: card, style)
        let left = CardMetrics.border + CardMetrics.side, room = width - 2 * left, indent = CardMetrics.indent
        var y = CardMetrics.border + CardMetrics.top
        let rest = CardMetrics.bottom + CardMetrics.border

        let question = Self.string(card.question, 13, .regular, style.color, lineHeight: 19.5)
        let place = CGRect(x: left + indent, y: y, width: room - indent - CardMetrics.buttonRoom, height: Self.height(question, room - indent - CardMetrics.buttonRoom))
        pieces.append(Piece(string: Self.string(card.isTopic ? "#" : "?", 13, .regular, style.color, lineHeight: 19.5), frame: CGRect(x: left, y: y, width: indent, height: 19.5)))
        pieces.append(Piece(string: question, frame: place))
        foldedHeight = Self.whole(y + 19.5 + rest)
        y = place.maxY

        func add(_ text: String, _ color: RGBA, after space: Double, size: Double = 13, sign: String? = nil) {
            if text.isEmpty { return }
            y += space
            let line = size * 1.55, x = sign == nil ? 0 : indent, string = Self.string(text, size, .light, color, lineHeight: line)
            let frame = CGRect(x: left + x, y: y, width: room - x, height: Self.height(string, room - x))
            if let sign {
                pieces.append(Piece(string: Self.string(sign, size, .light, CardMetrics.sign, lineHeight: line), frame: CGRect(x: left, y: y, width: indent, height: line)))
            }
            pieces.append(Piece(string: string, frame: frame))
            y = frame.maxY
        }
        add(body.lead, Palette.white, after: 8)
        for (index, point) in body.points.enumerated() { add(point, CardMetrics.text, after: index == 0 ? 7 : 4, sign: ">") }
        add(body.example, CardMetrics.example, after: 8)
        add(body.source, isWaiting ? style.color : CardMetrics.source, after: 8, size: 12)
        height = Self.whole(y + rest)
        spoken = ([card.question, body.lead] + body.points + [body.example, body.source]).filter { !$0.isEmpty }.joined(separator: ". ")
    }

    /// To the pixels of a Retina screen.
    private static func whole(_ height: Double) -> Double { (height * 2).rounded(.up) / 2 }

    /// Paints into a flipped view. Folded, only the question is left, in one line.
    func draw(isFolded: Bool) {
        for (index, piece) in pieces.enumerated() where index < 2 || !isFolded {
            if isFolded && index == 1 {
                let line = NSMutableAttributedString(attributedString: piece.string), whole = NSRange(location: 0, length: line.length)
                let style = NSMutableParagraphStyle()
                (style.minimumLineHeight, style.maximumLineHeight, style.lineBreakMode) = (19.5, 19.5, .byTruncatingTail)
                line.addAttribute(.paragraphStyle, value: style, range: whole)
                line.draw(with: CGRect(origin: piece.frame.origin, size: CGSize(width: piece.frame.width, height: 19.5)), options: Self.options.union(.truncatesLastVisibleLine))
            } else {
                piece.string.draw(with: piece.frame, options: Self.options)
            }
        }
    }

    private static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin]

    private static func height(_ string: NSAttributedString, _ width: Double) -> Double {
        string.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: options).height
    }

    /// The letters stand in the middle of their line, as in browsers. AppKit alone would put them at its bottom.
    private static func string(_ text: String, _ size: Double, _ weight: NSFont.Weight, _ color: RGBA, lineHeight: Double) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: weight), style = NSMutableParagraphStyle()
        (style.minimumLineHeight, style.maximumLineHeight) = (lineHeight, lineHeight)
        return NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: NSColor(color), .paragraphStyle: style,
            .baselineOffset: (lineHeight - (font.ascender - font.descender)) / 2
        ])
    }
}
