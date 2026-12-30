import CalendarCore
import ClaudeCore
import CountryCore
import Foundation
import HintCore
import IthildinKit
import NotchCore
import PixelCore
import RecorderCore
import SyncCore

// What the notch and the settings ask their data from. Real services and the demo both answer to these. Everyone calls
// `onChange` when its answers have become different, `IslandModel` sets it.

@MainActor
protocol Provider: AnyObject {
    var onChange: () -> Void { get set }
    /// False while there is no service behind it. The settings show its buttons switched off and say why.
    var isReady: Bool { get }
}

extension Provider {
    var isReady: Bool { true }
}

@MainActor
protocol ClaudeProviding: Provider {
    var sessions: [ClaudeSession] { get }
    var hookStatus: HookStatus { get }
    /// `request` is the one that was on the screen when the button was pressed.
    func answer(_ decision: PermissionDecision, request: String)
    func openHost(session: String)
    /// Looks at the settings of Claude Code again.
    func readHookStatus()
    /// Adds the hooks to the settings of Claude Code. Returns the copy of the file as it was before, if one was made.
    func connect() throws -> URL?
    func disconnect() throws -> URL?
}

/// A calendar to choose from.
struct CalendarChoice: Equatable, Identifiable {
    var id: String
    var title: String
}

/// The meeting a state of the calendar is about.
struct CalendarNews: Equatable {
    var event: DayEvent
    /// It is said once, without a light that repeats.
    var isCalm = false
}

@MainActor
protocol CalendarProviding: Provider {
    var access: AccessState { get }
    /// 0 is today. In any order, without events that last all day.
    func events(dayOffset: Int) -> [DayEvent]
    func requestAccess()
    /// What may be chosen as the calendar of this kind.
    func choices(for source: DayEvent.Source) -> [CalendarChoice]
    /// Nil when only the day can tell.
    func news(of state: StateID) -> CalendarNews?
    /// The owner has opened this address.
    func linkOpened(_ address: String)
    /// He says that he is in this meeting.
    func alreadyHere(_ id: String)
}

extension CalendarProviding {
    func news(of state: StateID) -> CalendarNews? { nil }
    func linkOpened(_ address: String) {}
    func alreadyHere(_ id: String) {}
}

/// Another program that does the work of a part. Until the owner takes over, the part keeps still.
struct Takeover: Equatable {
    var app: String
    /// It has to quit first.
    var isRunning: Bool
    /// False on a Mac that has never seen the other program: the part is simply switched on.
    var isReplacement = true
}

/// The owner has to see it before he agrees.
struct RecorderTakeoverPlan: Equatable {
    /// 0: for ever.
    var keepAudioDays: Int
    /// So many recordings are older already.
    var losingSound: Int
}

/// Why it is asked whether to stop the recording.
enum StopReason {
    /// The microphone is not used any more. No answer means to go on.
    case silence
    /// The program of the call is gone, or the recording has run for hours. No answer means to stop.
    case callIsOver, stillOn
}

/// What is known about a recording besides its texts.
struct RecordingFacts: Equatable, Sendable {
    /// Nil for a call that was not in the calendar.
    var title: String?
    var startedAt: Date
    var minutes: Int
    /// The sides of the call that can still be heard.
    var tracks: Set<Speaker> = []
    var isSoundDeleted = false
    var versions: [TranscriptVersion] = []
    /// Why there can be no other transcript. Nil when there can.
    var soundGap: SoundGap?
    /// Another transcript that was wanted and has not come, or is still on its way.
    var request: AnotherRequest?
}

/// Another transcript that has just been finished.
struct NewTranscript: Equatable {
    /// Of which recording.
    var id: String
    var model: SpeechModel
}

/// The answer to the wish to read one.
enum RecordingContent: Equatable, Sendable {
    /// `isWhole`: false when only the beginning has been read.
    case text(String, isWhole: Bool)
    case nothing, unreadable
}

@MainActor
protocol RecorderProviding: Provider {
    var phase: RecorderPhase { get }
    /// The event of today the call belongs to, once a call is on.
    var eventID: String? { get }
    /// The one the notch tells about, then the newest.
    var recent: [RecordingRow] { get }
    func start()
    func stop()
    func declineOffer()
    func keepRecording()
    /// The owner looks at it: the notch need not tell about it any more.
    func wasOpened(_ id: String)
    /// Nil when there is no such recording.
    func facts(of id: String) async -> RecordingFacts?
    /// At most so many bytes of it, without anything invisible. `model`: whose transcript, nil for the first one.
    func read(_ text: RecordingText, by model: SpeechModel?, of id: String, limit: Int) async -> RecordingContent
    /// Opens the sound in a player. False when it is not there.
    func play(_ side: Speaker, of id: String) -> Bool
    /// Shows this text in the Finder, or what there is instead of it.
    func showInFinder(_ id: String, _ text: RecordingText, by model: SpeechModel?)
    /// Transcribes a recording that has no transcript yet.
    func transcribe(_ id: String)
    /// One more transcript beside the others, by this model. The old ones and the summary stay as they are.
    /// False when that cannot be done now.
    func transcribeAgain(_ id: String, with model: SpeechModel) -> Bool
    /// Stops that, or takes the news away that it has failed.
    func forgetAnother(_ id: String)
    /// Nil when nothing of that kind was asked for since the start of the app, or it is done.
    func another(of id: String) -> AnotherStatus?
    /// The recording whose other transcript `trans` tells about. Nil when it tells about a first one.
    var transcribedAgain: String? { get }
    /// What `ready` tells about. Nil when that is a recording with its first transcript.
    var newTranscript: NewTranscript? { get }
    /// Whether this model can work here.
    func canTranscribe(with model: SpeechModel) -> Bool
    /// What has to be downloaded for it. Nil when nothing is on its way and nothing has failed.
    func speechFiles(of model: SpeechModel) -> SpeechFilesState?
    /// The owner wants another try for the chosen one.
    func bringSpeechFiles()
    /// What Apple's model knows, as identifiers of locales. Empty until `loadSpeechLanguages` has found out.
    var speechLanguages: [String] { get }
    func loadSpeechLanguages()
    /// What `ready` tells about is not wanted now.
    func putSummaryOff()
    /// The microphone and the sound of the calls.
    var soundAccess: AccessState { get }
    /// The microphone is allowed, the sound of the calls is not.
    var lacksOnlyCallAudio: Bool { get }
    func requestSoundAccess()
    /// Where the recordings lie while the owner has not chosen a place.
    var usualFolder: String { get }
    /// Nil once it is done, or when there is nothing to take over.
    var recorderTakeover: Takeover? { get }
    /// What taking over will do to the old recordings. Nil until `planTakeover` has found out.
    var takeoverPlan: RecorderTakeoverPlan? { get }
    func planTakeover()
    /// Does what the plan says. When that is not true any more there is only a new plan.
    func takeOverRecording()
    /// The program of the call that is on, for a call that is not in the calendar.
    var callName: String? { get }
    /// What the owner should know: why it does not record or transcribe.
    var recorderNote: Phrase? { get }
    /// What is missing in the recording that runs.
    var recordingTrouble: Phrase? { get }
    /// Why the recording has just ended by itself, until the owner has seen it.
    var cutOffNote: Phrase? { get }
    func dismissCutOff()
    var stopReason: StopReason { get }
    /// How loud both sides of the recording are. Only for the pictures: it is neither kept nor written down.
    func voices() -> Voices
    /// Nobody has answered whether to stop.
    func leaveStopUnanswered()
    /// Shows the recordings in the Finder.
    func openFolder()
}

extension RecorderProviding {
    func read(_ text: RecordingText, of id: String, limit: Int) async -> RecordingContent { await read(text, by: nil, of: id, limit: limit) }
    func showInFinder(_ id: String, _ text: RecordingText) { showInFinder(id, text, by: nil) }
    var transcribedAgain: String? { nil }
    var newTranscript: NewTranscript? { nil }
    var callName: String? { nil }
    var recorderNote: Phrase? { nil }
    var recordingTrouble: Phrase? { nil }
    var cutOffNote: Phrase? { nil }
    func dismissCutOff() {}
    func voices() -> Voices { Voices() }
    var stopReason: StopReason { .silence }
    var takeoverPlan: RecorderTakeoverPlan? { nil }
    func planTakeover() {}
    func leaveStopUnanswered() { keepRecording() }
    func openFolder() {}
    var speechLanguages: [String] { [] }
    func loadSpeechLanguages() {}
    func speechFiles(of model: SpeechModel) -> SpeechFilesState? { nil }
    func bringSpeechFiles() {}
}

extension RecorderProviding {
    var lacksOnlyCallAudio: Bool { false }
}

/// How a removal has ended.
struct Removal: Equatable {
    var removed = 0
    /// Changed since they were shown.
    var refused = 0
}

@MainActor
protocol SyncProviding: Provider {
    var state: SyncState { get }
    /// What the last pass has changed.
    var lastReport: SyncReport? { get }
    /// What the last dry run would have changed.
    var dryRunReport: SyncReport? { get }
    /// The copies that are ours and untouched. Nil until `findMirrored` has found them.
    var mirrored: [SyncCopy]? { get }
    /// How many marked events there are besides them.
    var otherCount: Int { get }
    /// The copies the last pass or dry run has left alone.
    var leftCopies: [SyncCopy] { get }
    /// Why the last pass or question has failed, in the words of the system.
    var problem: String? { get }
    var personalName: String { get }
    var workName: String { get }
    func syncNow(dryRun: Bool)
    func findMirrored()
    /// Removes exactly these, as far as nobody has changed them since. False when it cannot begin. The end is told by
    /// `removal` or `problem`.
    func remove(_ copies: [SyncCopy]) -> Bool
    var removal: Removal? { get }
    /// Agrees to what `SyncState.blocked` tells.
    func allowBlocked()
    /// Nil once it is done, or when there is nothing to take over.
    var syncTakeover: Takeover? { get }
    func takeOverSync()
}

@MainActor
protocol CountryProviding: Provider {
    var state: CountryState { get }
    /// Another program that shows the country too. It does no harm.
    var otherProgram: String? { get }
}

enum LoginState: Equatable {
    case off, on
    /// Registered, but the owner has to allow it in the settings of the system, or has forbidden it there.
    case needsApproval
    /// Off, and cannot be switched on: the app is not in the folder Applications.
    case wrongFolder
}

/// Starting together with the Mac.
@MainActor
protocol LoginProviding: Provider {
    /// As the system has it, not as it was once wished.
    var loginState: LoginState { get }
    /// Why the last click has done nothing, in the words of the system.
    var loginProblem: String? { get }
    /// Looks again: the system does not tell when it changes.
    func readLoginState()
    func openLoginSettings()
    func setLaunchesAtLogin(_ isOn: Bool)
}

/// A folder where Claude Code has been started, for the page of the settings.
struct HintProject: Equatable, Identifiable {
    /// In full.
    var path: String
    /// Other projects lie in it, or half of the home folder: it is not looked into until the owner switches it on.
    var isTooWide = false
    /// Whether answers are looked for in it.
    var isOn = true

    var id: String { path }
}

/// Short answers to questions, in a meeting and when the owner asks himself.
@MainActor
protocol HintProviding: Provider {
    var hints: HintState { get }
    /// The oldest first.
    var cards: [HintCard] { get }
    func setOn(_ isOn: Bool)
    /// Begins the question of the owner, or ends it.
    func toggleMicrophone()
    func ask(_ text: String)
    /// Whether his microphone is listened to in the call that is on, see `HintOwner`.
    func hearOwner(_ isWanted: Bool)
    /// Closed by the owner, or the stack has no more room for it.
    func close(_ id: Int)
    func pin(_ id: Int, _ isOn: Bool)
    /// The pointer has come to the card or has left it.
    func hover(_ id: Int, _ isOver: Bool)
    /// How loud the owner is while he asks. Only `me` counts, and only for the picture.
    func voices() -> Voices
    var projects: [HintProject] { get }
    /// Their page is on the screen: another one may have been started since.
    func lookForProjects()
    /// Nil while nobody knows.
    var indexedFiles: Int? { get }
}

extension HintProviding {
    func hearOwner(_ isWanted: Bool) {}
    func lookForProjects() {}
    func voices() -> Voices { Voices() }
}

/// Which states are on, the newest first. The real one works them out of the other providers.
@MainActor
protocol StateProviding: Provider {
    var active: [StateID] { get }
    /// The time in the zone and the calendar the day is counted in.
    var now: Date { get }
    var calendar: Calendar { get }
    /// Called every second while anything on the screen counts time.
    func secondPassed()
    /// Outside of the app: a browser.
    func open(_ link: URL)
}

@MainActor
struct Services {
    var states: any StateProviding
    var claude: any ClaudeProviding
    var calendar: any CalendarProviding
    var recorder: any RecorderProviding
    var sync: any SyncProviding
    var country: any CountryProviding
    var hints: any HintProviding
    var login: any LoginProviding
    /// Everything is made up.
    var isDemo = false

    var all: [any Provider] { [states, claude, calendar, recorder, sync, country, hints, login] }
}
