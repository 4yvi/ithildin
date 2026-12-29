import IthildinKit
import PixelCore

/// What the owner can ask for from the panel. The model hands it over to the services.
public enum StateAction: Hashable, Sendable {
    /// Answers to Claude, by request.
    case allow(String), always(String), deny(String)
    /// Brings the program with the session to the front.
    case openHost(String)
    case record, notNow, stopRecording, keepRecording
    /// The owner has read why the recording has stopped.
    case dismissCutOff
    /// By recording.
    case openSummary(String), openTranscript(String), transcribe(String), later
    /// Another transcript of a recording, by this model.
    case openVersion(String, SpeechModel)
    /// An address from an event.
    case openLink(String)
    /// The owner is in this meeting, however he has got there.
    case alreadyHere(String)
    case askForCalendarAccess
}

public struct StateButton: Equatable, Sendable {
    public var title: String
    public var action: StateAction
    /// What VoiceOver reads, when the title says too little.
    public var label: String?

    public init(_ title: String, _ action: StateAction, label: String? = nil) {
        self.title = title
        self.action = action
        self.label = label
    }
}

/// Somebody else's words the owner is to decide upon. They are shown as a whole or with a note that they are not.
public struct Quote: Equatable, Sendable {
    public var text: String
    /// How many characters are not in `text`.
    public var hidden: Int
    /// What "Always" would allow and where, in whole sentences.
    public var rules: String?

    public init(_ text: String, hidden: Int = 0, rules: String? = nil) {
        self.text = text
        self.hidden = hidden
        self.rules = rules
    }
}

/// What a state says: on the right of the notch, in the card and in a row under it.
public struct StateContent: Equatable, Sendable {
    // The strip.
    public var text: String?
    /// The text of the state that counts time is heavier.
    public var isBold: Bool
    public var mark: Mark?
    /// Shown only while the state is the main one.
    public var markIsForMain: Bool
    /// The mode of the icon when it depends on data, as the country of a flag does.
    public var artMode: String?
    /// The colour of the icon, when it is not that of the state.
    public var iconColor: RGBA?
    /// The state whose light it has instead of its own.
    public var shinesAs: StateID?
    /// The colours of the light, when they are not those of the state.
    public var lightColors: [RGBA]?
    public var progress: Double?
    /// The effect comes again as soon as it is over.
    public var repeatsEffect = false

    // The panel.
    public var title = ""
    public var detail = ""
    /// Follows the detail.
    public var quote: Quote?
    public var link: String?
    /// The first one is the main one.
    public var buttons: [StateButton] = []

    public init(
        text: String? = nil, isBold: Bool = false, mark: Mark? = nil, markIsForMain: Bool = false,
        artMode: String? = nil, lightColors: [RGBA]? = nil, progress: Double? = nil
    ) {
        self.text = text
        self.isBold = isBold
        self.mark = mark
        self.markIsForMain = markIsForMain
        self.artMode = artMode
        self.lightColors = lightColors
        self.progress = progress
    }
}
