import CalendarCore
import Foundation
import HintCore
import IthildinKit

/// What the hints need of the recorder. A replay brings its own.
@MainActor
protocol HintRecording: AnyObject {
    /// The recording that is on, from its first moment.
    var running: OngoingCall? { get }
    var call: OngoingCall? { get }
    /// Where it lies, once its sound is there.
    var recordingFolder: URL? { get }
    var recordingSince: Date? { get }
    /// Where the recordings lie, unless the owner has chosen another folder.
    var usualFolder: String { get }
    var tap: SoundTap { get }
    /// Whether it would notice a call.
    var isListening: Bool { get }
    /// A call or a recording is on, or may be about to.
    var isOnCall: Bool { get }
    /// Another program takes sound from a microphone. Nil while nobody has looked.
    var othersUseMicrophone: Bool? { get }
    /// The hints listen outside a meeting, or would if nobody else did. Then it has to look now and then by itself: a
    /// microphone that is open already does not tell that somebody else has begun to use it.
    var hintsWantMicrophone: Bool { get set }
    /// The program of the call takes sound from the microphone right now.
    var callUsesMicrophone: Bool { get }
    var watchesForHints: Bool { get set }
    /// Returns when the recording that has ended has let go of the sound.
    func soundClosed() async
    func liveSpeech(progress: (Int) -> Void) async throws -> LiveSpeech.Launch
}

extension RecorderService: HintRecording {}

@MainActor
protocol HintSpeech: AnyObject {
    var onEvent: (LiveSpeech.Event) -> Void { get set }
    var feed: LiveFeed { get }
    func start()
    func stop()
    func stopNow()
    func flush(_ voice: Voice)
    func reset(_ voice: Voice)
    func refresh()
}

extension LiveSpeech: HintSpeech {}

/// One source of sound that is open only for the hints.
protocol HintEar: Sendable {
    func start()
    /// `withHeadphones`: the owner has agreed to the microphone of Bluetooth headphones. Only that of the room asks.
    func start(withHeadphones: Bool)
    /// Returns when nothing comes any more.
    func stop() async
}

extension HintEar {
    func start(withHeadphones: Bool) { start() }
}

extension CallListener: HintEar {}
extension AskMicrophone: HintEar {}

enum HintEarEvent: Equatable, Sendable {
    case on, notAllowed
    /// It has given up. Why, for the log.
    case failed(String)
    /// In the menu of the system.
    case endedByOwner
    /// Of the room: it is on, but not open. It goes on by itself when that is over.
    case silent(RoomSilence)
}

/// Everything the hints touch outside of themselves. Tests and the replay bring their own.
@MainActor
struct HintWorld {
    typealias Ear = (_ listener: @escaping SoundTap.Listener, _ onEvent: @escaping @Sendable (HintEarEvent) -> Void) -> any HintEar

    var now: () -> Date = Date.init
    var claude: () -> ClaudeBinary?
    var limits = ClaudePool.Limits()
    /// With the folder of the recordings, nothing in which is read.
    var projects: @Sendable (_ recordings: URL) -> ProjectList
    var speech: (@escaping @MainActor () async throws -> LiveSpeech.Launch) -> any HintSpeech = { LiveSpeech(launch: $0) }
    var call: Ear = { listener, onEvent in
        CallListener(listener: listener) { event in
            switch event {
            case .on: onEvent(.on)
            // It tries again by itself.
            case .lost: break
            case .ended(let isByOwner): onEvent(isByOwner ? .endedByOwner : .failed("it has given up"))
            case .notAllowed: onEvent(.notAllowed)
            }
        }
    }
    /// For a question in a meeting.
    var microphone = HintWorld.microphone(isForRoom: false)
    /// Outside a meeting. Its sound comes as `.me` too.
    var room = HintWorld.microphone(isForRoom: true)
    /// Outside a meeting the speech helper stays for the next question of the owner.
    var speechLife = 120.0
    /// Whether topics are followed in a work meeting.
    var followsTopics = true

    private static func microphone(isForRoom: Bool) -> Ear {
        { listener, onEvent in
            AskMicrophone(isForRoom: isForRoom, listener: listener) { event in
                switch event {
                case .on: onEvent(.on)
                case .failed(let why): onEvent(.failed(why))
                case .notAllowed: onEvent(.notAllowed)
                case .silent(let why): onEvent(.silent(why))
                }
            }
        }
    }

    static func live(home: HomeFolder) -> HintWorld {
        let environment = ProcessInfo.processInfo.environment, userHome = FileManager.default.homeDirectoryForCurrentUser
        return HintWorld(
            claude: { ClaudeBinary(home: home, environment: environment, userHome: userHome) },
            projects: { ProjectList(home: home, environment: environment, userHome: userHome, recordings: $0) }
        )
    }
}
