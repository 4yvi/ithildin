import AppKit
import CalendarCore
import IthildinKit
import NotchCore
import PixelCore
import RecorderCore

/// Notices calls, records them when the owner says so and has them written down.
@MainActor
final class RecorderService: RecorderProviding {
    var onChange: () -> Void = {}
    /// A call or a recording has begun or ended. Comes before `onChange`.
    var onCall: () -> Void = {}
    /// Another program has begun to use the microphone, or does not any more. For the hints. Comes after `onCall`.
    var onMicrophone: () -> Void = {}
    /// The settings of the owner. They have to be passed on whenever they change.
    var settings: Settings { didSet { settingsChanged(from: oldValue) } }
    /// Without it a call goes by the name of its program.
    weak var meetings: (any MeetingLookup)?
    /// Makes these the settings of the whole app.
    var adopt: (Settings) -> Void = { _ in }
    /// The recording begins when this is over. Nil: at once.
    var beforeRecording: (() async -> Void)?

    /// The sound of a recording while it runs, for the hints.
    let tap = SoundTap()
    /// The hints are on: calls are noticed for them, also when this app does not record. That offers nothing.
    var hintsWantMicrophone = false { didSet { if hintsWantMicrophone != oldValue { scheduleLook() } } }
    var watchesForHints = false { didSet { if watchesForHints != oldValue { change { updateActivity() } } } }

    /// `isTranscribing` is different now: the hints may take more or less of the Mac, see `LiveSpeech.refresh`.
    var onTranscribing: () -> Void = {}
    private var quickEar: Task<Void, Never>?
    /// The owner has been asked for the sound and has answered.
    var onAccess: () -> Void = {}
    var isTranscribing: Bool { transcriber.isBusy }
    private var wasTranscribing = false

    private struct Recording {
        var folder: URL
        var manifest: RecordingManifest
        var sound: any SoundRecording
        /// The program of the call it was started in. Without one it never stops by itself.
        var app: String?
        /// The program that was heard last while it ran.
        var caller: String?
        /// Sides that cannot be heard right now.
        var lost: Set<SoundSide> = []
        /// The owner has said to go on, though the call seemed over. Silence is no question any more.
        var goesOn = false
        /// That program has gone since: when it comes back, it is another call.
        var hasLeft = false
        /// He has said so about silence at this time.
        var wentOnAt: Date?
        /// He knows that this call is over and wants to go on: its end is no question any more.
        var isEndSettled = false
        /// The call seems over, but he does not want to be asked: it ends soon unless the sound comes back.
        var endsSince: Date?
        /// When to ask whether it is still wanted. Nobody else would end it.
        var checkAt: Date?
    }

    /// A call the owner has already decided about. It may fall silent for a while: he has muted himself.
    private struct Handled {
        var app: String
        var meeting: String?
        var quietSince: Date?
        /// It has lasted. A voice message or a dictation says nothing about the call that comes after it.
        var isLong = false
    }

    /// A call from its real beginning on. Nobody leaves it by switching the microphone off.
    private struct Attended {
        var app: String
        var since: Date
        var meeting: String?
        var quietSince: Date?
        /// Nothing is played either since then. It is still the same call if the sound comes back at once.
        var letGoAt: Date?
    }

    /// Something is ready to be read. `model`: another transcript by it, nil for a recording that is done.
    private struct News {
        var name: String
        var model: SpeechModel?
        /// Since when the notch tells about it, once it is the first.
        var at: Date
    }

    private static let appName = OtherPrograms.Program.meetingReporter.name
    /// The first look at the recordings must not make the start of the app slower.
    static let firstLook: TimeInterval = 20
    /// A setting that deletes something may have been a slip.
    static let regret: TimeInterval = 60
    private static let day: TimeInterval = 86_400
    /// Whatever has used the microphone for less was no call.
    static let shortestCall: TimeInterval = 60
    /// A call that lets go of the sound so soon after the answer about silence was over then already.
    static let sameEnd: TimeInterval = 60
    /// Not every change is told. While it matters it is looked at now and then.
    private static let pause: TimeInterval = 2
    /// A pause in a call. After a longer one it is a new call.
    static let longestPause: TimeInterval = 300
    /// Other headphones take less. After more the program has left one call and joined another.
    static let longestChange: TimeInterval = 8
    /// How often to look whether a call without a microphone still plays: the system may forget to tell.
    private static let mutedLook: TimeInterval = 60
    /// An hour takes about 80 MB. The rest of the Mac needs some room too.
    static let spaceToBegin: Int64 = 500_000_000, spaceToGoOn: Int64 = 150_000_000
    private static let spaceLook: TimeInterval = 30
    /// No answer to a question about the end ends the recording.
    static let answerTime: TimeInterval = 30
    /// How long a recording may run on without its call, and one that never had a call.
    static let checkAfterCall: TimeInterval = 2 * 3600, checkWithoutCall: TimeInterval = 4 * 3600
    /// A call that is still on is not asked about, only looked at again after this.
    static let checkAgain: TimeInterval = 900
    /// Nobody says nothing for so long in a call that is still on.
    static let longestSilence: TimeInterval = 1800

    private let world: RecorderWorld
    private let transcriber: Transcriber
    /// The owner has let this app do the work of Meeting Reporter.
    private var isOurs: Bool
    private var hasUnreadSettings: Bool
    /// What the owner agrees to, and what it was made from.
    private var plan: (settings: Settings, old: MeetingReporterImport, shown: RecorderTakeoverPlan)?
    private var planNumber = 0
    private var watch = CallWatch()
    private var isStarted = false, isAllowed = false
    /// Whether it would notice a call.
    private(set) var isListening = false

    private var recording: Recording?
    /// The microphone is being opened.
    private var starting: Recording?
    private var stopsAtOnce = false
    /// The recording that waits for the end of its sound, by its number: nothing is on yet.
    private var waitingStart: Int?
    private var startNumber = 0
    /// Files that are still being closed.
    private var closing: Set<String> = []
    /// The sound of them.
    private var closingSound: Task<Void, Never>?
    private var callSince: Date?
    private var callMeeting: CurrentMeeting?
    private var attended: Attended?
    /// The sound system has answered the last time.
    private var isSoundKnown = false
    private var offeredAt: Date?
    private var asked: (at: Date, why: StopReason)?
    private var handled: Handled?

    private var rows: [SessionRow] = []
    private var transcribingSince: Date?
    /// Held while there is work.
    private var awake: (any NSObjectProtocol)?
    var isAwake: Bool { awake != nil }
    /// The notch tells about the first one. The others wait until it is opened, put off or has had its time.
    private var news: [News] = []
    private var problem: Phrase?
    /// The recording has ended by itself, and the owner has not closed the news. `isLoud`: the card is still open.
    private var cutOff: (at: Date, why: Phrase, isLoud: Bool)?
    /// Nothing is deleted before.
    private var regretUntil = Date.distantPast

    private(set) var speechLanguages: [String] = []

    private(set) var watchTimer: Timer?
    private(set) var upkeepTimer: Timer?
    private var spaceTimer: Timer?
    private var questionTimer: Timer?
    /// The answer of the sound system is awaited: is the call still on?
    private var isChecking = false
    private var lastSnapshot: AudioSnapshot?

    init(world: RecorderWorld, settings: Settings) {
        self.world = world
        self.settings = settings
        (isOurs, hasUnreadSettings) = (world.memory.has(.recorderIsOurs), world.memory.has(.meetingReporterWasUnreadable))
        transcriber = Transcriber(engines: world.engines)
        transcriber.language = { [weak self] in self?.settings.language ?? .en }
        transcriber.writesSummary = { [weak self] in self?.settings.writesSummary ?? false }
        transcriber.choice = { [weak self] in self?.settings.speechChoice ?? SpeechChoice() }
        transcriber.onWaiting = { [weak self] in
            guard let self else { return }
            self.change { self.problem = self.problem ?? self.missingModel }
            self.readRows()
        }
        transcriber.onChange = { [weak self] in self?.transcriberChanged() }
        transcriber.files.onChange = { [weak self] in self?.transcriberChanged() }
        transcriber.files.onArrival = { [weak self] model in
            guard let self, self.isAllowed, model == self.settings.speechModel else { return }
            // What has waited for it is taken up.
            self.upkeep(in: 0)
        }
        transcriber.onFinished = { [weak self] name in
            guard let self, self.isAllowed else { return }
            // Before any other transcript, and instead of an earlier recording.
            self.change { self.news = [News(name: name, at: self.world.now())] + self.news.filter { $0.model != nil } }
        }
        transcriber.onAnother = { [weak self] name, model in
            guard let self, self.isAllowed else { return }
            let rest = self.news.filter { $0.name != name || $0.model != model }
            self.change { self.news = rest + [News(name: name, model: model, at: self.world.now())] }
        }
        world.signals.onSnapshot = { [weak self] in self?.received($0) }
    }

    /// The app has started.
    func begin() {
        isStarted = true
        // Nobody has recorded here before: there is nothing to take over.
        if !isOurs && !world.hasPredecessor() { takeOver() }
        change { updateActivity() }
    }

    /// The app quits: what is being recorded is kept, what is being written down begins anew next time.
    func end() {
        isStarted = false
        world.signals.stop()
        [watchTimer, upkeepTimer, spaceTimer, questionTimer].forEach { $0?.invalidate() }
        abandonStart()
        for var open in [recording, starting].compactMap({ $0 }) {
            open.sound.stopNow()
            open.manifest.endedAt = world.now()
            write(open)
        }
        (recording, starting) = (nil, nil)
        transcriber.stopNow()
    }

    // MARK: - Who may do the work

    private func takeOver() {
        world.memory.set(.recorderIsOurs)
        isOurs = world.memory.has(.recorderIsOurs)
    }

    var recorderTakeover: Takeover? {
        let isRunning = world.isOldAppRunning()
        return isOurs && !isRunning ? nil : Takeover(app: Self.appName, isRunning: isRunning)
    }

    var takeoverPlan: RecorderTakeoverPlan? { isOurs ? nil : plan?.shown }

    /// Our settings with those of Meeting Reporter in them.
    private func merged(_ old: MeetingReporterImport) -> Settings {
        var new = settings
        switch old {
        case .absent: break
        case .unreadable: new.keepAudioDays = 0
        case .found(let old):
            (new.offersToRecord, new.writesSummary, new.keepAudioDays) = (old.suggestOnCall, old.summarize, old.retentionDays)
            new.recordingsFolder = old.recordingsFolder?.path ?? ""
        }
        return new
    }

    func planTakeover() {
        if isOurs || world.isOldAppRunning() { return onChange() }
        planNumber += 1
        let number = planNumber, old = world.oldSettings(), new = merged(old), now = world.now()
        let root = folder(new), days = new.keepAudioDays
        change { plan = nil }
        Task { [weak self] in
            let count = await Task.detached { RetentionCleaner.due(root: root, retentionDays: days, now: now).count }.value
            guard let self, self.planNumber == number, !self.isOurs else { return }
            self.change { self.plan = (new, old, RecorderTakeoverPlan(keepAudioDays: days, losingSound: count)) }
        }
    }

    func takeOverRecording() {
        if isOurs || world.isOldAppRunning() { return onChange() }
        let old = world.oldSettings(), new = merged(old)
        // Something has changed since the owner has looked at it.
        guard let plan, plan.old == old, plan.settings == new else { return planTakeover() }
        if new != settings { adopt(new) }
        guard settings.keepAudioDays == new.keepAudioDays, settings.recordingsFolder == new.recordingsFolder else {
            return NSLog("Ithildin has not taken over the recordings: the settings were not kept")
        }
        change {
            if old == .unreadable {
                world.memory.set(.meetingReporterWasUnreadable)
                hasUnreadSettings = true
            }
            self.plan = nil
            regretUntil = world.now() + Self.regret
            takeOver()
            updateActivity()
        }
    }

    /// Meeting Reporter has started or has quit.
    func programsChanged() { change { updateActivity() } }

    /// Two programs must not write down the same recordings, and what is switched off does nothing. A recording that runs
    /// goes on beside Meeting Reporter, but not when the part is switched off: it could not be seen any more.
    private func updateActivity() {
        let isOn = settings.enabledParts.contains(.meet)
        let isAllowed = isStarted && isOn && isOurs && !world.isOldAppRunning()
        if isAllowed != self.isAllowed {
            self.isAllowed = isAllowed
            if isAllowed {
                if problem == .switchRecorderOn { problem = nil }
                readRows()
                upkeep(in: Self.firstLook)
                // The call was noticed for the hints alone. Now it can be recorded.
                if watchesForHints, isListening, watch.isOn, current == nil, handled == nil, settings.offersToRecord { offeredAt = world.now() }
            } else {
                upkeepTimer?.invalidate()
                upkeepTimer = nil
                transcriber.cancelAll()
                (news, offeredAt) = ([], nil)
            }
        }
        if !isOn { stop() }
        let listens = isStarted && (isAllowed || recording != nil || starting != nil || watchesForHints)
        if listens == isListening { return }
        isListening = listens
        if listens { return world.signals.start() }
        world.signals.stop()
        isSoundKnown = false
        watch = CallWatch()
        (callSince, callMeeting, handled, attended) = (nil, nil, nil, nil)
        scheduleLook()
    }

    private func settingsChanged(from old: Settings) {
        let new = settings
        if new == old || !isStarted { return }
        change {
            if !new.asksWhenCallEnds && asked?.why == .silence { asked = nil }
            if !new.offersToRecord { offeredAt = nil }
            updateActivity()
            // Not with the first meeting: that would wait for it.
            if new.speechModel != old.speechModel { transcriber.files.keep(new.speechModel) }
            guard isAllowed else { return }
            if new.recordingsFolder != old.recordingsFolder { readRows() }
            if new.speechModel != old.speechModel {
                if [.cannotTranscribe, .gigaNotReady, .gigaNotDownloaded].contains(problem) { problem = nil }
                // What has waited for a model is taken up.
                if world.engines.canTranscribe(with: new.speechModel) { upkeep(in: Self.firstLook) }
            }
            if new.recordingsFolder != old.recordingsFolder || new.keepAudioDays != old.keepAudioDays {
                regretUntil = world.now() + Self.regret
                upkeep(in: Self.regret)
            }
        }
    }

    // MARK: - Calls

    private func received(_ snapshot: AudioSnapshot?) {
        guard isListening else { return }
        lastSnapshot = snapshot ?? lastSnapshot
        isSoundKnown = snapshot != nil
        defer { if isChecking { check() } }
        change {
            guard let snapshot else { return leaveBrowser() }
            defer { leaveBrowser() }
            watch.recorded = current?.caller
            for event in watch.update(snapshot, now: world.now()) {
                switch event {
                case .started(let app): callStarted(app)
                case .quiet: callFellSilent()
                case .letGo(let app): callLetGo(app)
                case .back(let app): callIsBack(app)
                case .gone(let app): programLeft(app)
                }
            }
        }
        scheduleLook()
    }

    /// One look when a wait is over. No timer while nothing is going on.
    private func scheduleLook() {
        watchTimer?.invalidate()
        let now = world.now()
        var wait: TimeInterval? = watch.deadline.map { $0 > now ? $0.timeIntervalSince(now) + 0.05 : 5 }
        // Our own recording keeps the microphone running, so the device does not tell when the call lets go of it.
        if watch.candidate != nil || current != nil && watch.app != nil { wait = min(wait ?? Self.pause, Self.pause) }
        // The hints may keep it running too.
        if hintsWantMicrophone && isListening { wait = min(wait ?? Self.pause, Self.pause) }
        if let attended, attended.quietSince != nil, attended.letGoAt == nil { wait = min(wait ?? Self.mutedLook, Self.mutedLook) }
        watchTimer = wait.map { wait in timer(in: wait) { $0.world.signals.look() } }
    }

    private func timer(in seconds: TimeInterval, _ action: @escaping @MainActor (RecorderService) -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        timer.tolerance = min(1, seconds / 20)
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func callStarted(_ app: String) {
        let now = world.now()
        callSince = now
        callMeeting = meetings?.currentMeeting(at: now)
        attend(app)
        // Whoever speaks again is not silent, and his call is not over.
        asked = nil
        if var open = recording {
            // Another program is another call, and so is the same one after its call was over.
            if open.caller != app || open.hasLeft || open.isEndSettled { (open.goesOn, open.hasLeft) = (false, false) }
            (open.isEndSettled, open.wentOnAt, open.endsSince) = (false, nil, nil)
            open.checkAt = open.app == nil ? now + Self.checkWithoutCall : nil
            if open.app != nil { open.app = app }
            open.caller = app
            // Begun before the call: now it is known what it is about.
            if open.manifest.appName == nil {
                open.manifest.appName = CallApps.name(app)
                if open.manifest.eventID == nil { (open.manifest.eventID, open.manifest.eventTitle) = (callMeeting?.id, callMeeting?.title) }
                write(open)
            }
            recording = open
            return
        }
        if starting != nil || !isAllowed || !settings.offersToRecord { return }
        if let handled, handled.app == app, handled.meeting == callMeeting?.id,
           handled.quietSince.map({ now.timeIntervalSince($0) < Self.longestPause }) ?? true {
            self.handled?.quietSince = nil
            return
        }
        offeredAt = now
    }

    private func attend(_ app: String) {
        soundIsBack()
        if attended?.app == app {
            attended?.quietSince = nil
        } else {
            attended = Attended(app: app, since: world.now(), meeting: callMeeting?.id)
        }
    }

    /// After a real pause it is not the call it was.
    private func soundIsBack() {
        guard let letGoAt = attended?.letGoAt else { return }
        if world.now().timeIntervalSince(letGoAt) >= Self.longestChange { attended = nil } else { attended?.letGoAt = nil }
    }

    /// A browser may play music for hours after a call. Without the microphone the call lasts only as long as its meeting.
    private func leaveBrowser() {
        let now = world.now()
        guard let attended, CallApps.isBrowser(attended.app), let quiet = attended.quietSince,
              now.timeIntervalSince(quiet) >= Self.longestPause else { return }
        let call = OngoingCall(since: attended.since, eventID: attended.meeting)
        if meetings?.isMeetingOn(of: call, at: now) != true { self.attended = nil }
    }

    /// Only a hint: the owner may have muted himself. So it is only a question.
    private func callFellSilent() {
        (callSince, callMeeting, offeredAt) = (nil, nil, nil)
        attended?.quietSince = world.now()
        if watch.lasted >= Self.shortestCall { handled?.isLong = true }
        // One that still plays something is a call with the microphone switched off, however short it has been.
        let isMuted = watch.app.map { lastSnapshot?.plays($0) == true } ?? false
        if handled?.isLong == true || isMuted { handled?.quietSince = world.now() } else { handled = nil }
        if let recording, !recording.goesOn, asked == nil, settings.asksWhenCallEnds { asked = (world.now(), .silence) }
        // A browser stays when its call is over. Without this nobody would ever ask.
        checkLater()
        scheduleQuestion()
    }

    /// The program neither listens nor plays. Unlike silence this ends the recording, unless the owner says no.
    private func callLetGo(_ app: String) {
        attended?.letGoAt = world.now() - CallWatch.endDelay
        if handled?.isLong == false { handled = nil }
        guard let recording, recording.app == app, !recording.isEndSettled, asked == nil || asked?.why == .silence else { return }
        let now = world.now()
        if let wentOnAt = recording.wentOnAt, now.timeIntervalSince(wentOnAt) < Self.sameEnd {
            self.recording?.isEndSettled = true
        } else if settings.asksWhenCallEnds {
            ask(.callIsOver)
        } else {
            self.recording?.endsSince = now
            scheduleQuestion()
        }
    }

    /// The headphones were changed, or something else plays in the browser.
    private func callIsBack(_ app: String) {
        soundIsBack()
        guard let recording, recording.app == app else { return }
        self.recording?.endsSince = nil
        // It was only taken for the end he had answered about.
        if recording.wentOnAt != nil { self.recording?.isEndSettled = false }
        if asked?.why == .callIsOver {
            asked = recording.goesOn || !settings.asksWhenCallEnds ? nil : (world.now(), .silence)
        }
        scheduleQuestion()
    }

    /// It has let go of the sound before, so the end of the recording is on its way or has been settled.
    private func programLeft(_ app: String) {
        (handled, attended) = (nil, nil)
        if current?.caller == app { edit { $0.hasLeft = true } }
    }

    /// Unlike silence this needs an answer.
    private func ask(_ why: StopReason) {
        change {
            asked = (world.now(), why)
            recording?.endsSince = nil
        }
        scheduleQuestion()
    }

    /// Nobody has said no. If the call comes back after all, it is offered again.
    private func stopUnanswered() {
        change {
            stop()
            handled = nil
        }
    }

    private func scheduleQuestion() {
        questionTimer?.invalidate()
        isChecking = false
        let since = asked.flatMap { $0.why == .silence ? nil : $0.at } ?? recording?.endsSince
        let due = since.map { $0 + Self.answerTime } ?? recording?.checkAt
        questionTimer = recording == nil ? nil : due.map { due in
            timer(in: max(0.1, due.timeIntervalSince(world.now()))) { $0.lookAtQuestion() }
        }
    }

    /// Whether an answer has not come in time, or it is time to ask again.
    func lookAtQuestion() {
        let now = world.now()
        if let asked, asked.why != .silence {
            if now >= asked.at + Self.answerTime { return stopUnanswered() }
        } else if let since = recording?.endsSince {
            // The setting may have been changed meanwhile.
            if now >= since + Self.answerTime { return settings.asksWhenCallEnds ? ask(.callIsOver) : stopUnanswered() }
        } else if let checkAt = recording?.checkAt, now >= checkAt {
            // Nothing tells when a program falls silent, so it is looked at now. Without an answer the last one counts.
            isChecking = true
            questionTimer = timer(in: 5) { $0.check() }
            return world.signals.look()
        }
        scheduleQuestion()
    }

    /// The question comes with an end, so never in the middle of a call.
    private func check() {
        guard isChecking, let recording else { return }
        isChecking = false
        if !isCallOn(recording) { return ask(.stillOn) }
        self.recording?.checkAt = world.now() + Self.checkAgain
        scheduleQuestion()
    }

    /// Somebody may only listen for hours, with his microphone switched off. Then his program plays, and something is heard.
    private func isCallOn(_ recording: Recording) -> Bool {
        if watch.isOn { return true }
        guard let caller = recording.caller, lastSnapshot?.plays(caller) == true else { return false }
        return recording.lost.contains(.call) || recording.sound.silentFor < Self.longestSilence
    }

    private func checkLater() {
        guard let recording else { return }
        self.recording?.checkAt = world.now() + (recording.app == nil ? Self.checkWithoutCall : Self.checkAfterCall)
    }

    func declineOffer() {
        change {
            offeredAt = nil
            settle()
        }
    }

    func dismissCutOff() { change { cutOff = nil } }

    /// No more offers for the call that is on.
    private func settle() {
        guard let app = watch.app, watch.isOn else { return }
        let isSame = handled?.app == app && handled?.meeting == callMeeting?.id
        handled = Handled(app: app, meeting: callMeeting?.id, isLong: isSame && handled?.isLong == true)
    }

    func keepRecording() {
        change {
            checkLater()
            let isOver = asked.map { $0.why != .silence } ?? false
            recording?.isEndSettled = isOver
            recording?.wentOnAt = isOver ? nil : world.now()
            asked = nil
            recording?.goesOn = true
            recording?.endsSince = nil
        }
        scheduleQuestion()
    }

    /// He may not even be there. After silence the recording goes on, but the end of the call will end it. The news of
    /// a recording that has ended by itself stays, only its card does not.
    func leaveStopUnanswered() {
        change {
            cutOff?.isLoud = false
            if let asked, asked.why != .silence { stopUnanswered() }
            asked = nil
        }
    }

    // MARK: - Recording

    /// The owner has pressed Record.
    func start() {
        if recording != nil || starting != nil { return }
        guard isAllowed else {
            return change { problem = settings.enabledParts.contains(.meet) ? nil : .switchRecorderOn }
        }
        if soundAccess == .granted { return beginRecording() }
        change {
            settle()
            (offeredAt, problem) = (nil, .recorderNeedsAccess)
        }
        world.access.ask { [weak self] in
            if self?.soundAccess == .granted { self?.start() }
        }
    }

    private func beginRecording() {
        guard (world.freeSpace(folder) ?? .max) >= Self.spaceToBegin else {
            return change {
                settle()
                (offeredAt, problem) = (nil, .diskIsFull)
                cutOff?.why = .diskIsFull
            }
        }
        watch.beginNow()
        let now = world.now(), app = watch.isOn ? watch.app : nil
        let meeting = callMeeting ?? meetings?.currentMeeting(at: now)
        let manifest = RecordingManifest(
            startedAt: now, trigger: app == nil ? .manual : .callDetected, tracks: RetentionPolicy.audioFiles,
            eventID: meeting?.id, eventTitle: meeting?.title, appName: app.flatMap(CallApps.name)
        )
        do {
            var open = Recording(
                folder: try SessionStore.create(in: folder, manifest), manifest: manifest, sound: world.makeSound(tap), app: app, caller: app
            )
            if app == nil { open.checkAt = now + Self.checkWithoutCall }
            // The microphone may be on before it is known here, so it is shown from now on.
            change {
                starting = open
                stopsAtOnce = false
                (offeredAt, cutOff, problem) = (nil, nil, nil)
                if let app {
                    (callSince, callMeeting) = (callSince ?? now, meeting)
                    attend(app)
                }
                settle()
            }
            startNumber += 1
            let number = startNumber
            waitingStart = beforeRecording == nil ? nil : number
            Task { [weak self, open, beforeRecording] in
                if let beforeRecording {
                    await beforeRecording()
                    // The owner has thought better of it, or the app has quit.
                    guard let self, self.waitingStart == number else { return }
                    self.waitingStart = nil
                }
                do {
                    try await open.sound.start(in: open.folder) { event in
                        Task { @MainActor in self?.heard(event, of: open.folder) }
                    }
                    self?.recordingBegan()
                } catch {
                    self?.recordingFailed(open.folder, error)
                }
            }
        } catch { recordingFailed(nil, error) }
    }

    /// Stopped before anything was on: nothing is left of it.
    private func abandonStart() {
        guard waitingStart != nil, let open = starting else { return }
        waitingStart = nil
        SessionStore.discard(open.folder)
        change {
            (starting, asked) = (nil, nil)
            updateActivity()
        }
        scheduleLook()
    }

    private func recordingBegan() {
        // The app has quit in the meantime.
        guard let open = starting else { return }
        change {
            (recording, starting) = (open, nil)
            // The call may have fallen silent before the sound was there.
            if let app = open.app, open.checkAt == nil, !watch.isOn {
                checkLater()
                if watch.app != app || watch.hasLetGo { callLetGo(app) }
            }
            updateActivity()
            if stopsAtOnce { stop() }
        }
        lookAtSpace()
        scheduleQuestion()
        scheduleLook()
    }

    /// Something has happened to the sound.
    private func heard(_ event: SoundEvent, of folder: URL) {
        guard folder == current?.folder else { return }
        change {
            switch event {
            case .lost(let side): edit { $0.lost.insert(side) }
            case .back(let side): edit { $0.lost.remove(side) }
            case .stoppedByOwner: stop()
            case .cannotWrite: endEarly(.recordingCutOff)
            }
        }
    }

    /// What is there is kept, and the owner has to know that no more is coming.
    private func endEarly(_ why: Phrase) {
        change {
            stop()
            (problem, cutOff) = (why, (world.now(), why, true))
        }
    }

    /// Now and then: a full disk would cost more than the end of the recording.
    func lookAtSpace() {
        spaceTimer?.invalidate()
        spaceTimer = nil
        guard let recording else { return }
        if (world.freeSpace(recording.folder) ?? .max) < Self.spaceToGoOn { return endEarly(.diskIsFullStopped) }
        spaceTimer = timer(in: Self.spaceLook) { $0.lookAtSpace() }
    }

    /// The one that runs, from the first moment on.
    private var current: Recording? { recording ?? starting }

    private func edit(_ change: (inout Recording) -> Void) {
        if recording != nil { change(&recording!) } else if starting != nil { change(&starting!) }
    }

    private func recordingFailed(_ folder: URL?, _ error: any Error) {
        NSLog("Ithildin cannot record: %@", error.localizedDescription)
        if let folder { SessionStore.discard(folder) }
        change {
            (starting, offeredAt) = (nil, nil)
            problem = soundAccess == .granted ? .cannotRecord : .recorderNeedsAccess
            updateActivity()
        }
    }

    func stop() {
        if waitingStart != nil { return abandonStart() }
        if starting != nil { stopsAtOnce = true }
        guard var open = recording else { return }
        change {
            (recording, asked) = (nil, nil)
            scheduleQuestion()
            open.manifest.endedAt = world.now()
            settle()
            closing.insert(open.folder.lastPathComponent)
            updateActivity()
        }
        let last = closingSound
        closingSound = Task { [weak self, open] in
            await open.sound.stop()
            self?.closed(open)
            await last?.value
        }
    }

    /// Returns when nothing of an ended recording is open any more.
    func soundClosed() async { await closingSound?.value }

    private func closed(_ open: Recording) {
        write(open)
        let name = open.folder.lastPathComponent
        change {
            closing.remove(name)
            // Beside Meeting Reporter the recording waits in its folder.
            guard isAllowed else { return }
            rows.insert(SessionRow(name: name, manifest: open.manifest, status: nil, hasTranscript: false), at: 0)
            transcriber.files.forgive(settings.speechModel)
            if canWriteDown(open.folder) { transcriber.enqueue(open.folder) } else { problem = problem ?? missingModel }
        }
    }

    private func write(_ open: Recording) {
        do { try SessionStore.write(open.manifest, in: open.folder) } catch {
            NSLog("Ithildin cannot write a manifest: %@", error.localizedDescription)
        }
    }

    // MARK: - The folder of the recordings

    var usualFolder: String { world.usualFolder.path }

    var folder: URL { folder(settings) }

    private func folder(_ settings: Settings) -> URL {
        let chosen = settings.recordingsFolder
        guard !chosen.isEmpty else { return world.usualFolder }
        let url = URL(fileURLWithPath: chosen, isDirectory: true)
        if let inside = world.onlyInside, !(url.standardizedFileURL.path + "/").hasPrefix(inside.standardizedFileURL.path + "/") {
            return world.usualFolder
        }
        return url
    }

    func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        world.open(folder)
    }

    private func readRows() {
        let root = folder, known = Set(rows.map(\.name))
        Task { [weak self] in
            let rows = await Task.detached(priority: .utility) { SessionStore.rows(in: root) }.value
            self?.received(rows, from: root, known: known)
        }
    }

    /// A recording that has ended since the reading began may be missing in it. `known`: what was in the list then.
    private func received(_ rows: [SessionRow], from root: URL, known: Set<String>) {
        guard root == folder && isAllowed else { return }
        let read = known.union(rows.map(\.name))
        change { self.rows = self.rows.filter { !read.contains($0.name) } + rows }
    }

    private func upkeep(in seconds: TimeInterval) {
        upkeepTimer?.invalidate()
        upkeepTimer = timer(in: max(seconds, regretUntil.timeIntervalSince(world.now()))) { $0.upkeep() }
    }

    /// Gives an end to what a crash has cut off, deletes old sound and takes up what is not written down. After the start,
    /// after a change of the settings, and once a day.
    func upkeep() {
        upkeepTimer?.invalidate()
        upkeepTimer = nil
        guard isAllowed else { return }
        upkeep(in: Self.day)
        transcriber.files.keep(settings.speechModel)
        let root = folder, days = settings.keepAudioDays, now = world.now(), runID = transcriber.runID, log = world.dueLog
        let hold = transcriber.hold
        let known = Set(rows.map(\.name))
        let busy = Set([recording, starting].compactMap { $0?.folder.lastPathComponent }).union(closing)
        Task { [weak self] in
            let (pending, rows) = await Task.detached(priority: .utility) {
                SessionStore.closeUnfinished(in: root, except: busy, now: now)
                RetentionCleaner.run(root: root, retentionDays: days, now: now, log: log, hold: hold)
                let infos = SessionStore.sessionFolders(in: root).map(SessionStore.info)
                return (SessionScanner.pending(infos, currentRunID: runID), SessionStore.rows(in: root))
            }.value
            guard let self, self.isAllowed, root == self.folder else { return }
            self.received(rows, from: root, known: known)
            for name in pending where !busy.contains(name) {
                let session = root.appendingPathComponent(name, isDirectory: true)
                if self.canWriteDown(session) { self.transcriber.enqueue(session) }
            }
        }
    }

    // MARK: - Texts

    private func transcriberChanged() {
        stayAwake()
        if isTranscribing != wasTranscribing {
            wasTranscribing = isTranscribing
            onTranscribing()
        }
        change {
            transcribingSince = transcriber.isBusy ? transcribingSince ?? world.now() : nil
            // It is there now, or there is another try.
            if problem == .gigaNotDownloaded, speechFiles(of: .giga)?.hasFailed != true { problem = nil }
        }
    }

    /// Without a word the system may slow down an app that shows nothing new. The Mac itself may still fall asleep.
    private func stayAwake() {
        let isBusy = transcriber.isBusy || transcriber.files.isDownloading
        if isBusy == isAwake { return }
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = isBusy ? ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Transcribing") : nil
    }

    func speechFiles(of model: SpeechModel) -> SpeechFilesState? { transcriber.files.state(of: model) }

    func bringSpeechFiles() { transcriber.files.keep(settings.speechModel) }

    /// The program that listens for the hints, whatever model writes the recordings down. Brings the files first; `progress`,
    /// from 0 to 100, is only told when some are missing. An earlier failure does not count.
    func liveSpeech(progress: (Int) -> Void = { _ in }) async throws -> LiveSpeech.Launch {
        guard canTranscribe(with: .giga) else { throw SpeechProblem.notHere }
        transcriber.files.forgive(.giga)
        try await transcriber.files.wait(for: .giga, progress: progress)
        bringQuickEar()
        return try await world.engines.liveSpeech(isBeside: isTranscribing)
    }

    /// Nobody waits for it, and nobody is told when it does not come: the next time it is tried again.
    private func bringQuickEar() {
        if quickEar != nil { return }
        quickEar = Task { [weak self, engines = world.engines] in
            do {
                if try await engines.bringQuickEar() { self?.onTranscribing() }
            } catch { NSLog("Ithildin has not got the model that hears questions sooner: %@", error.localizedDescription) }
            self?.quickEar = nil
        }
    }

    func transcribe(_ id: String) {
        guard isAllowed, rows.contains(where: { $0.name == id }) else { return }
        let session = folder.appendingPathComponent(id, isDirectory: true)
        guard canWriteDown(session) else { return change { problem = missingModel } }
        transcriber.files.forgive(settings.speechModel)
        transcriber.enqueue(session, isAsked: true)
    }

    /// Only for a recording that is done: until then its first transcript is on its way.
    func transcribeAgain(_ id: String, with model: SpeechModel) -> Bool {
        guard isAllowed, let row = rows.first(where: { $0.name == id }).map(row), row.stage == .ready, row.hasTranscript else { return false }
        transcriber.files.forgive(model)
        transcriber.enqueueAnother(
            folder.appendingPathComponent(id, isDirectory: true), SpeechChoice(model: model, language: settings.speechLanguage)
        )
        return true
    }

    func forgetAnother(_ id: String) {
        if let session = Self.session(id, in: folder) { transcriber.forgetAnother(session) }
    }

    func another(of id: String) -> AnotherStatus? { transcriber.another[id] }

    var transcribedAgain: String? { transcriber.anotherName }
    var newTranscript: NewTranscript? { news.first.flatMap { one in one.model.map { NewTranscript(id: one.name, model: $0) } } }

    /// A recording that has its transcript needs no speech model, only the summary is missing.
    private func canWriteDown(_ session: URL) -> Bool {
        canTranscribe(with: settings.speechModel) || SessionStore.hasText(SessionStore.transcriptFile, in: session)
    }

    private var missingModel: Phrase {
        if canTranscribe(with: settings.speechModel) { return .gigaNotDownloaded }
        return settings.speechModel == .giga ? .gigaNotReady : .cannotTranscribe
    }

    func canTranscribe(with model: SpeechModel) -> Bool { world.engines.canTranscribe(with: model) }

    func loadSpeechLanguages() {
        guard speechLanguages.isEmpty else { return }
        Task { [weak self, engines = world.engines] in
            let languages = await engines.languages(of: .apple)
            guard let self, self.speechLanguages != languages else { return }
            self.speechLanguages = languages
            self.onChange()
        }
    }

    func wasOpened(_ id: String) { news.firstIndex { $0.name == id }.map(forget) }

    /// Nil when the name is none of ours, or a link stands in its place.
    private nonisolated static func session(_ id: String, in root: URL) -> URL? {
        let session = root.appendingPathComponent(id, isDirectory: true)
        return RetentionPolicy.isSessionFolderName(id) && SessionStore.isFolder(session) ? session : nil
    }

    private nonisolated static func sides(in session: URL) -> Set<Speaker> {
        Set([Speaker.me, .others].filter { (SessionStore.size(of: $0.track, in: session) ?? 0) >= SessionScanner.minTrackBytes })
    }

    func facts(of id: String) async -> RecordingFacts? {
        let root = folder
        return await Task.detached(priority: .userInitiated) {
            guard let session = Self.session(id, in: root) else { return nil }
            return SessionStore.manifest(in: session).map { manifest in
                RecordingFacts(
                    title: manifest.eventTitle ?? manifest.appName, startedAt: manifest.startedAt,
                    minutes: Int(((manifest.duration ?? 0) / 60).rounded()), tracks: Self.sides(in: session),
                    isSoundDeleted: manifest.audioDeletedAt != nil, versions: SessionStore.versions(in: session),
                    soundGap: SessionStore.soundGap(in: session), request: SessionStore.request(in: session)
                )
            }
        }.value
    }

    func read(_ text: RecordingText, by model: SpeechModel?, of id: String, limit: Int) async -> RecordingContent {
        let root = folder, file = text.file(by: model)
        return await Task.detached(priority: .userInitiated) {
            guard let session = Self.session(id, in: root), SessionStore.hasText(file, in: session) else { return .nothing }
            guard let found = SessionStore.text(file, in: session, limit: limit) else { return .unreadable }
            return .text(ReadableText.clean(found.text), isWhole: found.isWhole)
        }.value
    }

    func play(_ side: Speaker, of id: String) -> Bool {
        guard let session = Self.session(id, in: folder), Self.sides(in: session).contains(side) else { return false }
        world.play(session.appendingPathComponent(side.track))
        return true
    }

    /// Selects the file, or the other one. Without any the folder opens: a click always leads somewhere.
    func showInFinder(_ id: String, _ text: RecordingText, by model: SpeechModel?) {
        guard let session = Self.session(id, in: folder) else { return openFolder() }
        let files = [text.file(by: model)] + RecordingText.allCases.map(\.file)
        if let there = files.first(where: { SessionStore.hasText($0, in: session) }) {
            world.reveal(session.appendingPathComponent(there))
        } else {
            world.open(session)
        }
    }

    func putSummaryOff() { if !news.isEmpty { forget(0) } }

    private func forget(_ index: Int) {
        change {
            news.remove(at: index)
            // The time of the next one begins only now.
            if index == 0 && !news.isEmpty { news[0].at = world.now() }
        }
    }

    /// The one the notch tells about stands first, then the newest.
    var recent: [RecordingRow] {
        let shown = news.first?.name ?? transcriber.currentName
        return rows.filter { $0.name == shown }.map(row) + rows.filter { $0.name != shown }.map(row)
    }

    private func row(_ session: SessionRow) -> RecordingRow {
        let manifest = session.manifest, live = transcriber.live[session.name]
        let status = live ?? session.status
        let stage: RecordingRow.Stage = switch status?.state {
        case .done: .ready
        case .failed: .failed(status?.error ?? "")
        // What another start of the app has begun waits for its turn.
        case .transcribing, .summarizing, .downloadingModel: live == nil ? .waiting : .transcribing(Double(status?.overallPercent ?? 0) / 100)
        case .queued, nil: .waiting
        }
        // What this app has worked on is newer than the list.
        let place = live.map { _ in folder.appendingPathComponent(session.name, isDirectory: true) }
        return RecordingRow(
            id: session.name, title: manifest.eventTitle ?? manifest.appName, eventID: manifest.eventID, startedAt: manifest.startedAt,
            minutes: Int(((manifest.duration ?? 0) / 60).rounded()), stage: stage,
            summaryProblem: status?.state == .done ? status?.error : nil,
            hasTranscript: place.map { SessionStore.hasText(SessionStore.transcriptFile, in: $0) } ?? session.hasTranscript,
            hasSummary: place.map { SessionStore.hasText(SessionStore.summaryFile, in: $0) } ?? session.hasSummary
        )
    }

    // MARK: - Answers

    var phase: RecorderPhase {
        if let current {
            let since = current.manifest.startedAt
            return asked == nil ? .recording(since: since) : .askingStop(since: since)
        }
        if recorderTakeover != nil { return .standby(reason: Self.appName) }
        if callSince != nil { return offeredAt == nil ? .inCall : .offering }
        return problem == .recorderNeedsAccess ? .noPermission(kind: "sound") : .idle
    }

    var states: [StateID: Date] {
        var states: [StateID: Date] = [:]
        switch phase {
        case .recording(let since): states[.rec] = since
        case .askingStop: states[.stop] = asked?.at
        case .offering: states[.offer] = offeredAt
        case .inCall: states[.call] = callSince
        case .idle, .standby, .noPermission: break
        }
        if let cutOff {
            if cutOff.isLoud { states[.stop] = cutOff.at } else { states[.call] = states[.call] ?? cutOff.at }
        }
        states[.trans] = transcribingSince
        states[.ready] = news.first?.at
        return states
    }

    /// The recording that is on, for the calendar.
    var running: OngoingCall? { current.map { OngoingCall(since: $0.manifest.startedAt, eventID: $0.manifest.eventID) } }

    /// Where the recording that is on lies, and since when. Nil until its sound is there.
    var recordingFolder: URL? { recording?.folder }
    var recordingSince: Date? { recording?.manifest.startedAt }

    /// The call that is on, for the calendar too. As long as something is played it goes on, however long he says nothing.
    var call: OngoingCall? {
        guard let attended, attended.letGoAt == nil else { return nil }
        if !isSoundKnown, let quiet = attended.quietSince, world.now().timeIntervalSince(quiet) >= Self.longestPause { return nil }
        return OngoingCall(since: attended.since, eventID: attended.meeting)
    }

    var eventID: String? { current?.manifest.eventID ?? callMeeting?.id }
    var callName: String? { current?.manifest.appName ?? (watch.isOn ? watch.app.flatMap(CallApps.name) : nil) }

    /// A call or a recording is on, also while the owner has muted himself: his program still plays then.
    var isOnCall: Bool { current != nil || watch.isOn || watch.candidate != nil || call != nil }

    /// Another program, also one that is not for calls. Nil while nobody looks or the sound system does not answer.
    var othersUseMicrophone: Bool? { isListening && isSoundKnown ? lastSnapshot?.isMicrophoneTaken : nil }

    /// Not while the owner has muted himself in a program that lets go of the microphone for that.
    var callUsesMicrophone: Bool {
        guard isListening, isSoundKnown, let app = attended?.app else { return false }
        return lastSnapshot?.listens(app) == true
    }

    /// It cannot record, or has stopped by itself.
    var hasFailed: Bool {
        cutOff != nil || problem.map { [.cannotRecord, .diskIsFull, .diskIsFullStopped, .recordingCutOff].contains($0) } == true
    }
    /// What could not be written down since the start of the app.
    var failedTexts: [String] { transcriber.live.filter { $0.value.state == .failed }.map(\.key) }
    /// The recordings another transcript has failed of, until the owner has read why or tries again.
    var failedAgain: [String] { transcriber.another.filter { !$0.value.isActive }.map(\.key) }

    var recorderNote: Phrase? {
        problem ?? (hasUnreadSettings && settings.keepAudioDays == 0 ? .oldSettingsUnreadable : nil)
    }

    var cutOffNote: Phrase? { cutOff?.why }
    var stopReason: StopReason { asked?.why ?? .silence }

    var recordingTrouble: Phrase? {
        guard let lost = current?.lost, !lost.isEmpty else { return nil }
        return lost.count > 1 ? .nothingIsHeard : lost.contains(.microphone) ? .microphoneIsLost : .callIsLost
    }

    func voices() -> Voices {
        guard var voices = recording?.sound.voices() else { return Voices() }
        // Without a fresh answer the sound may well come from the loudspeakers.
        voices.isOnHeadphones = isListening && isSoundKnown && lastSnapshot?.isOnHeadphones == true
        return voices
    }

    var soundAccess: AccessState { world.access.permissions().state }
    var lacksOnlyCallAudio: Bool { world.access.permissions().lacksOnlyCallAudio }

    func requestSoundAccess() {
        world.access.ask { [weak self] in
            guard let self else { return }
            if self.soundAccess == .granted { self.problem = nil }
            self.onAccess()
            self.onChange()
        }
    }

    private struct Shown: Equatable {
        var phase: RecorderPhase, states: [StateID: Date], recent: [RecordingRow]
        var eventID, callName: String?
        var reason: StopReason, note, trouble: Phrase?, takeover: Takeover?, plan: RecorderTakeoverPlan?
        var another: [String: AnotherStatus], transcribedAgain: String?, newTranscript: NewTranscript?, files: [SpeechFilesState?]
    }

    private var shown: Shown {
        Shown(
            phase: phase, states: states, recent: recent, eventID: eventID, callName: callName, reason: stopReason, note: recorderNote,
            trouble: recordingTrouble, takeover: recorderTakeover, plan: takeoverPlan, another: transcriber.another,
            transcribedAgain: transcribedAgain, newTranscript: newTranscript, files: SpeechModel.allCases.map(speechFiles)
        )
    }

    private var depth = 0
    private var lastShown: Shown?
    private var lastCalls: [OngoingCall?] = [nil, nil]
    private var lastMicrophone: (isOnCall: Bool, others: Bool?, call: Bool) = (false, nil, false)

    /// Tells the others once, when everything is in its place, and only if there is something to tell.
    private func change(_ edit: () -> Void) {
        if depth > 0 { return edit() }
        depth += 1
        edit()
        depth -= 1
        let calls = [running, call]
        if calls != lastCalls {
            lastCalls = calls
            onCall()
        }
        let microphone = (isOnCall: isOnCall, others: othersUseMicrophone, call: callUsesMicrophone)
        if microphone != lastMicrophone {
            lastMicrophone = microphone
            onMicrophone()
        }
        let now = shown
        if now == lastShown { return }
        lastShown = now
        onChange()
    }
}
