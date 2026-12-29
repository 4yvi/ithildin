import IthildinKit
import PixelCore

/// The parts of the app. Each can be switched off.
public enum Part: String, CaseIterable, Codable, Sendable {
    case claude, cal, meet, mirror, flag, hint
}

/// Everything the notch can show.
public enum StateID: String, CaseIterable, Codable, Sendable {
    case idle
    case work, ask, done, err
    case soon, last, begun
    case offer, rec, call, also, stop, trans, ready
    case sync, synced
    case flag
    /// The hints are on, and they listen to the question of the owner.
    case hint, hear

    public var spec: StateSpec { StateSpec.all[self] ?? StateSpec(nil, 0, .crab, "still", .idle, Palette.grey) }

    public var name: Phrase {
        switch self {
        case .idle: .idle
        case .work: .working
        case .ask: .needsPermission
        case .done: .done
        case .err: .error
        case .soon: .meetingSoon
        case .last: .meetingInAMinute
        case .begun: .meetingHasBegun
        case .offer: .recordTheMeeting
        case .rec: .recording
        case .call: .meetingNotRecorded
        case .also: .anotherOneStarted
        case .stop: .stopRecordingQuestion
        case .trans: .transcript
        case .ready: .summaryReady
        case .sync: .calendarSync
        case .synced: .calendarsInSync
        case .flag: .countryChanged
        case .hint: .hints
        case .hear: .hearingYou
        }
    }

    /// The place of the state in the notch, counted from the camera to the edges. It never changes.
    public var slot: Int {
        switch self {
        case .trans, .ready: 3
        default:
            switch spec.part {
            case .claude: 0
            case .cal: 1
            case .meet: 2
            case .mirror: 4
            case .flag, nil: 5
            case .hint: 6
            }
        }
    }
}

/// How a state looks and behaves.
public struct StateSpec: Equatable, Sendable {
    public var part: Part?
    /// The higher, the more important.
    public var order: Int
    public var art: Art
    /// Empty for a flag: the country comes with the content.
    public var artMode: String
    public var motion: Motion
    public var color: RGBA
    /// When the icon keeps a colour of its own.
    public var iconColor: RGBA?
    /// Flashes when the state appears as the main one.
    public var bursts = 0
    /// A flash again every so many seconds.
    public var repeatSeconds: Int?
    /// Opens the card by itself.
    public var opensCard = false
    /// How long the card waits, and what comes after.
    public var cardSeconds: Int?
    public var onTimeout: StateID?

    init(
        _ part: Part?, _ order: Int, _ art: Art, _ artMode: String, _ motion: Motion, _ color: RGBA,
        iconColor: RGBA? = nil, bursts: Int = 0, repeats: Int? = nil, opensCard: Bool = false,
        cardSeconds: Int? = nil, onTimeout: StateID? = nil
    ) {
        self.part = part
        self.order = order
        self.art = art
        self.artMode = artMode
        self.motion = motion
        self.color = color
        self.iconColor = iconColor
        self.bursts = bursts
        self.repeatSeconds = repeats
        self.opensCard = opensCard
        self.cardSeconds = cardSeconds
        self.onTimeout = onTimeout
    }

    static let all: [StateID: StateSpec] = [
        .idle: StateSpec(nil, 0, .crab, "still", .idle, Palette.grey),
        .work: StateSpec(.claude, 30, .crab, "work", .run, Palette.claude),
        .ask: StateSpec(
            .claude, 80, .crab, "ask", .blink, Palette.yellow,
            iconColor: Palette.claude, bursts: 1, repeats: 4, opensCard: true
        ),
        .done: StateSpec(.claude, 44, .crab, "done", .calm, Palette.green, iconColor: Palette.claude, bursts: 2),
        .err: StateSpec(.claude, 75, .crab, "err", .blink, Palette.red, iconColor: Palette.claude, bursts: 1),
        .soon: StateSpec(.cal, 60, .cal, "", .calm, Palette.blue, bursts: 1),
        .last: StateSpec(.cal, 88, .cal, "", .steady, Palette.blue, bursts: 1),
        .begun: StateSpec(.cal, 87, .cal, "now", .steady, Palette.blue, bursts: 1),
        .offer: StateSpec(
            .meet, 95, .tel, "", .blink, Palette.red,
            bursts: 1, repeats: 5, opensCard: true, cardSeconds: 30, onTimeout: .call
        ),
        .rec: StateSpec(.meet, 55, .mic, "rec", .breath, Palette.red, bursts: 1),
        .call: StateSpec(.meet, 50, .moff, "still", .calm, Palette.blue),
        .also: StateSpec(.cal, 52, .cal, "now", .calm, Palette.blue, bursts: 1),
        .stop: StateSpec(
            .meet, 90, .tel, "", .blink, Palette.red,
            bursts: 1, repeats: 5, opensCard: true, cardSeconds: 30, onTimeout: .rec
        ),
        .trans: StateSpec(.meet, 40, .doc, "type", .run, Palette.coral),
        .ready: StateSpec(.meet, 45, .doc, "", .calm, Palette.green, bursts: 2, opensCard: true),
        .sync: StateSpec(.mirror, 15, .syn, "run", .run, Palette.teal),
        .synced: StateSpec(.mirror, 20, .syn, "", .calm, Palette.teal, bursts: 1),
        .flag: StateSpec(.flag, 43, .flag, "", .calm, Palette.white, bursts: 2),
        .hint: StateSpec(.hint, 1, .hmic, "still", .run, Palette.hint),
        // Under everything that opens a card, see `Ordering.visible`.
        .hear: StateSpec(.hint, 89, .hmic, "rec", .run, Palette.hint)
    ]
}
