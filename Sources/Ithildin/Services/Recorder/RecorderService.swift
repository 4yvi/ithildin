import AppKit
import CalendarCore
import NotchCore
import RecorderCore

/// Notices calls, records them when the owner says so and has them written down.
@MainActor
final class RecorderService: RecorderProviding {
    var onChange: () -> Void = {}
    /// Until somebody gives the real ones, nothing is ever deleted.
    var settings: () -> Settings = {
        var settings = Settings()
        settings.keepAudioDays = 0
        return settings
    }
    /// For the settings that come from Meeting Reporter.
    var changeSettings: ((inout Settings) -> Void) -> Void = { _ in }
    /// Without it a call goes by the name of its program.
    weak var meetings: (any MeetingLookup)?

    private struct Recording {
        var folder: URL
        var manifest: RecordingManifest
        var sound: any SoundRecording
        /// The program of the call it was started in. Without one it never stops by itself.
        var app: String?
        /// The owner has said to go on, though the call seemed over.
        var goesOn = false
    }

    /// A call the owner has already decided about. It may fall silent for a while: he has muted himself.
    private struct Handled {
        var app: String
        var meeting: String?
        var quietSince: Date?
    }

    private static let appName = "Meeting Reporter"
    /// The first look at the recordings must not make the start of the app slower.
    static let firstLook: TimeInterval = 20
    /// A setting that deletes something may have been a slip.
    static let regret: TimeInterval = 60
    private static let day: TimeInterval = 86_400
    /// A pause in a call. After a longer one it is a new call.
    static let longestPause: TimeInterval = 300
    private nonisolated static let rowLimit = 30

    private let world: RecorderWorld
    private let transcriber: Transcriber
    private var memory = RecorderMemory()
    private var known = Settings()
    private var watch = CallWatch()
    private var programs: AnyObject?
    private var isStarted = false, isAllowed = false, isListening = false

    private var recording: Recording?
    /// The microphone is being opened.
    private var starting: Recording?
    private var stopsAtOnce = false
    /// Files that are still being closed.
    private var closing: Set<String> = []
    private var callSince: Date?
    private var callMeeting: CurrentMeeting?
    private var offeredAt: Date?
    private var askedAt: Date?
    private var handled: Handled?

    private var rows: [SessionRow] = []
    private var transcribingSince: Date?
    private var ready: (name: String, at: Date)?
    private var problem: Phrase?

    private var watchTimer: Timer?
    private var upkeepTimer: Timer?

    init(world: RecorderWorld) {
        self.world = world
        transcriber = Transcriber(engines: world.engines)
        if let data = try? Data(contentsOf: world.memory), let kept = try? JSONDecoder().decode(RecorderMemory.self, from: data) { memory = kept }
        transcriber.language = { [weak self] in self?.settings().language ?? .en }
        transcriber.writesSummary = { [weak self] in self?.settings().writesSummary ?? false }
        transcriber.onChange = { [weak self] in self?.transcriberChanged() }
        transcriber.onFinished = { [weak self] name in
            guard let self, self.isAllowed else { return }
            self.change { self.ready = (name, self.world.now()) }
        }
        world.signals.onSnapshot = { [weak self] in self?.received($0) }
    }

    /// The app has started.
    func begin() {
        isStarted = true
        if !memory.hasImported { bringSettings() }
        // Nobody has recorded here before: there is nothing to take over.
        if !memory.hasTakenOver && !world.hasPredecessor() { remember { $0.hasTakenOver = true } }
        known = settings()
        programs = world.watchPrograms { [weak self] in self?.programsChanged() }
        change { updateActivity() }
    }

    /// The app quits: what is being recorded is kept, what is being written down begins anew next time.
    func end() {
        isStarted = false
        programs = nil
        world.signals.stop()
        [watchTimer, upkeepTimer].forEach { $0?.invalidate() }
        for var open in [recording, starting].compactMap({ $0 }) {
            open.sound.stopNow()
            open.manifest.endedAt = world.now()
            write(open)
        }
        (recording, starting) = (nil, nil)
        transcriber.stopNow()
    }

    // MARK: - Who may do the work

    private func bringSettings() {
        switch world.readOldSettings() {
        case .absent: break
        case .unreadable:
            changeSettings { $0.keepAudioDays = 0 }
            memory.importHasFailed = true
        case .found(let old):
            changeSettings { new in
                (new.offersToRecord, new.writesSummary, new.keepAudioDays) = (old.suggestOnCall, old.summarize, old.retentionDays)
                new.recordingsFolder = old.recordingsFolder?.path ?? ""
            }
        }
        remember { $0.hasImported = true }
    }

    @discardableResult
    private func remember(_ edit: (inout RecorderMemory) -> Void) -> Bool {
        var new = memory
        edit(&new)
        do {
            try FileManager.default.createDirectory(at: world.memory.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(new).write(to: world.memory, options: .atomic)
            memory = new
            return true
        } catch {
            NSLog("Ithildin cannot write %@: %@", world.memory.lastPathComponent, error.localizedDescription)
            return false
        }
    }

    var recorderTakeover: Takeover? {
        let isRunning = world.isOldAppRunning()
        return memory.hasTakenOver && !isRunning ? nil : Takeover(app: Self.appName, isRunning: isRunning)
    }

    func takeOverRecording() {
        if memory.hasTakenOver || world.isOldAppRunning() { return onChange() }
        change {
            remember { $0.hasTakenOver = true }
            updateActivity()
        }
    }

    private func programsChanged() {
        change { updateActivity() }
        // The program of the call may have quit.
        if isListening { world.signals.look() }
    }

    /// Two programs must not write down the same recordings, and what is switched off does nothing. A recording that runs
    /// goes on beside Meeting Reporter, but not when the part is switched off: it could not be seen any more.
    private func updateActivity() {
        let isOn = known.enabledParts.contains(.meet)
        let isAllowed = isStarted && isOn && memory.hasTakenOver && !world.isOldAppRunning()
        if isAllowed != self.isAllowed {
            self.isAllowed = isAllowed
            if isAllowed {
                if problem == .switchRecorderOn { problem = nil }
                readRows()
                upkeep(in: Self.firstLook)
            } else {
                upkeepTimer?.invalidate()
                upkeepTimer = nil
                transcriber.cancelAll()
                (ready, offeredAt) = (nil, nil)
            }
        }
        if !isOn { stop() }
        let listens = isStarted && (isAllowed || recording != nil || starting != nil)
        if listens == isListening { return }
        isListening = listens
        if listens { return world.signals.start() }
        world.signals.stop()
        watch = CallWatch()
        (callSince, callMeeting, handled) = (nil, nil, nil)
        scheduleLook()
    }

    func settingsChanged() {
        let new = settings(), old = known
        if new == old { return }
        known = new
        change {
            if !new.asksWhenCallEnds { askedAt = nil }
            if !new.offersToRecord { offeredAt = nil }
            updateActivity()
            guard isAllowed else { return }
            if new.recordingsFolder != old.recordingsFolder { readRows() }
            if new.recordingsFolder != old.recordingsFolder || new.keepAudioDays != old.keepAudioDays { upkeep(in: Self.regret) }
        }
    }

    // MARK: - Calls

    private func received(_ snapshot: AudioSnapshot?) {
        guard isListening else { return }
        change {
            guard let snapshot else { return }
            for event in watch.update(snapshot, now: world.now()) {
                switch event {
                case .started(let app): callStarted(app)
                case .quiet: callFellSilent()
                case .gone(let app): callIsOver(app)
                }
            }
        }
        scheduleLook()
    }

    /// One look when a wait is over. No timer while nothing is going on.
    private func scheduleLook() {
        watchTimer?.invalidate()
        watchTimer = watch.deadline.map { deadline in
            let now = world.now(), wait = deadline > now ? deadline.timeIntervalSince(now) + 0.05 : 5
            return timer(in: wait) { $0.world.signals.look() }
        }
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
        askedAt = nil
        if var open = recording {
            open.goesOn = false
            if open.app != nil { open.app = app }
            // Begun before the call: now it is known what it is about.
            if open.manifest.appName == nil {
                open.manifest.appName = CallApps.name(app)
                if open.manifest.eventID == nil { (open.manifest.eventID, open.manifest.eventTitle) = (callMeeting?.id, callMeeting?.title) }
                write(open)
            }
            recording = open
            return
        }
        if starting != nil || !isAllowed || !known.offersToRecord { return }
        if let handled, handled.app == app, handled.meeting == callMeeting?.id,
           handled.quietSince.map({ now.timeIntervalSince($0) < Self.longestPause }) ?? true {
            self.handled?.quietSince = nil
            return
        }
        offeredAt = now
    }

    /// Only a hint: the owner may have muted himself. So it is only a question.
    private func callFellSilent() {
        (callSince, callMeeting, offeredAt) = (nil, nil, nil)
        handled?.quietSince = world.now()
        if let recording, !recording.goesOn, known.asksWhenCallEnds { askedAt = world.now() }
    }

    /// A fact. A question that nobody has answered is answered by it.
    private func callIsOver(_ app: String) {
        handled = nil
        if let recording, recording.app == app, !recording.goesOn { stop() }
    }

    func declineOffer() {
        change {
            offeredAt = nil
            settle()
        }
    }

    /// No more offers for the call that is on.
    private func settle() {
        if let app = watch.app, watch.isOn { handled = Handled(app: app, meeting: callMeeting?.id) }
    }

    func keepRecording() {
        change {
            askedAt = nil
            recording?.goesOn = true
        }
    }

    /// He may not even be there. The recording goes on, but the end of the program will end it.
    func leaveStopUnanswered() { change { askedAt = nil } }

    // MARK: - Recording

    /// The owner has pressed Record.
    func start() {
        if recording != nil || starting != nil { return }
        guard isAllowed else {
            return change { problem = known.enabledParts.contains(.meet) ? nil : .switchRecorderOn }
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
        let now = world.now(), app = watch.isOn ? watch.app : nil
        let meeting = callMeeting ?? meetings?.currentMeeting(at: now)
        let manifest = RecordingManifest(
            startedAt: now, trigger: app == nil ? .manual : .callDetected, tracks: RetentionPolicy.audioFiles,
            eventID: meeting?.id, eventTitle: meeting?.title, appName: app.flatMap(CallApps.name)
        )
        do {
            let open = Recording(
                folder: try SessionStore.create(in: folder, manifest), manifest: manifest, sound: world.makeSound(), app: app
            )
            starting = open
            stopsAtOnce = false
            settle()
            Task { [weak self] in
                do {
                    try await open.sound.start(in: open.folder)
                    self?.recordingBegan()
                } catch {
                    self?.recordingFailed(open.folder, error)
                }
            }
        } catch { recordingFailed(nil, error) }
    }

    private func recordingBegan() {
        // The app has quit in the meantime.
        guard let open = starting else { return }
        change {
            (recording, starting, offeredAt, problem) = (open, nil, nil, nil)
            updateActivity()
            if stopsAtOnce { stop() }
        }
    }

    private func recordingFailed(_ folder: URL?, _ error: any Error) {
        NSLog("Ithildin cannot record: %@", error.localizedDescription)
        if let folder { SessionStore.discard(folder) }
        change {
            (starting, offeredAt) = (nil, nil)
            problem = world.access.state() == .granted ? .cannotRecord : .recorderNeedsAccess
            updateActivity()
        }
    }

    func stop() {
        if starting != nil { stopsAtOnce = true }
        guard var open = recording else { return }
        change {
            (recording, askedAt) = (nil, nil)
            open.manifest.endedAt = world.now()
            settle()
            closing.insert(open.folder.lastPathComponent)
            updateActivity()
        }
        Task { [weak self, open] in
            await open.sound.stop()
            self?.closed(open)
        }
    }

    private func closed(_ open: Recording) {
        write(open)
        let name = open.folder.lastPathComponent
        change {
            closing.remove(name)
            // Beside Meeting Reporter the recording waits in its folder.
            guard isAllowed else { return }
            rows.insert(SessionRow(name: name, manifest: open.manifest, status: nil, hasTranscript: false), at: 0)
            if world.engines.canTranscribe { transcriber.enqueue(open.folder) } else { problem = .cannotTranscribe }
        }
    }

    private func write(_ open: Recording) {
        do { try SessionStore.write(open.manifest, in: open.folder) } catch {
            NSLog("Ithildin cannot write a manifest: %@", error.localizedDescription)
        }
    }

    // MARK: - The folder of the recordings

    var usualFolder: String { world.usualFolder.path }

    var folder: URL {
        let chosen = settings().recordingsFolder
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
        let root = folder
        Task { [weak self] in
            let rows = await Task.detached(priority: .utility) { SessionStore.rows(in: root, limit: Self.rowLimit) }.value
            self?.received(rows, from: root)
        }
    }

    private func received(_ rows: [SessionRow], from root: URL) {
        if root == folder && isAllowed { change { self.rows = rows } }
    }

    private func upkeep(in seconds: TimeInterval) {
        if let timer = upkeepTimer, timer.isValid, timer.fireDate.timeIntervalSinceNow < seconds { return }
        upkeepTimer?.invalidate()
        upkeepTimer = timer(in: seconds) { $0.upkeep() }
    }

    /// Gives an end to what a crash has cut off, deletes old sound and takes up what is not written down. After the start,
    /// after a change of the settings, and once a day.
    func upkeep() {
        upkeepTimer?.invalidate()
        upkeepTimer = nil
        guard isAllowed else { return }
        upkeep(in: Self.day)
        let root = folder, days = settings().keepAudioDays, now = world.now(), runID = transcriber.runID
        let busy = Set([recording, starting].compactMap { $0?.folder.lastPathComponent }).union(closing)
        Task { [weak self] in
            let (pending, rows) = await Task.detached(priority: .utility) {
                SessionStore.closeUnfinished(in: root, except: busy, now: now)
                RetentionCleaner.run(root: root, retentionDays: days, now: now)
                let infos = SessionStore.sessionFolders(in: root).map(SessionStore.info)
                return (SessionScanner.pending(infos, currentRunID: runID), SessionStore.rows(in: root, limit: Self.rowLimit))
            }.value
            guard let self, self.isAllowed, root == self.folder else { return }
            self.received(rows, from: root)
            guard self.world.engines.canTranscribe else { return }
            for name in pending where !busy.contains(name) { self.transcriber.enqueue(root.appendingPathComponent(name, isDirectory: true)) }
        }
    }

    // MARK: - Texts

    private func transcriberChanged() {
        change { transcribingSince = transcriber.isWorking ? transcribingSince ?? world.now() : nil }
    }

    func transcribe(_ id: String) {
        guard isAllowed, rows.contains(where: { $0.name == id }) else { return }
        guard world.engines.canTranscribe else { return change { problem = .cannotTranscribe } }
        transcriber.enqueue(folder.appendingPathComponent(id, isDirectory: true), isAsked: true)
    }

    func openSummary(_ id: String) { open(id, [SessionStore.summaryFile, SessionStore.transcriptFile]) }
    func openTranscript(_ id: String) { open(id, [SessionStore.transcriptFile]) }

    private func open(_ id: String, _ files: [String]) {
        if id == ready?.name { putSummaryOff() }
        guard RetentionPolicy.isSessionFolderName(id) else { return }
        let session = folder.appendingPathComponent(id, isDirectory: true)
        if let file = files.first(where: { SessionStore.hasText($0, in: session) }) { world.open(session.appendingPathComponent(file)) }
    }

    func putSummaryOff() { change { ready = nil } }

    /// The one the notch tells about stands first, then the newest.
    var recent: [RecordingRow] {
        let shown = ready?.name ?? transcriber.currentName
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
        return RecordingRow(
            id: session.name, title: manifest.eventTitle ?? manifest.appName, eventID: manifest.eventID, startedAt: manifest.startedAt,
            minutes: Int(((manifest.duration ?? 0) / 60).rounded()), stage: stage
        )
    }

    // MARK: - Answers

    var phase: RecorderPhase {
        if let recording {
            let since = recording.manifest.startedAt
            return askedAt == nil ? .recording(since: since) : .askingStop(since: since)
        }
        if recorderTakeover != nil { return .standby(reason: Self.appName) }
        if callSince != nil { return offeredAt == nil ? .inCall : .offering }
        return problem == .recorderNeedsAccess ? .noPermission(kind: "sound") : .idle
    }

    var states: [StateID: Date] {
        var states: [StateID: Date] = [:]
        switch phase {
        case .recording(let since): states[.rec] = since
        case .askingStop: states[.stop] = askedAt
        case .offering: states[.offer] = offeredAt
        case .inCall: states[.call] = callSince
        case .idle, .standby, .noPermission: break
        }
        states[.trans] = transcribingSince
        states[.ready] = ready?.at
        return states
    }

    var eventID: String? { recording?.manifest.eventID ?? callMeeting?.id }
    var callName: String? { recording?.manifest.appName ?? (watch.isOn ? watch.app.flatMap(CallApps.name) : nil) }

    var recorderNote: Phrase? {
        problem ?? (memory.importHasFailed && settings().keepAudioDays == 0 ? .oldSettingsUnreadable : nil)
    }

    var soundAccess: AccessState { world.access.state() }

    func requestSoundAccess() {
        world.access.ask { [weak self] in
            guard let self else { return }
            if self.soundAccess == .granted { self.problem = nil }
            self.onChange()
        }
    }

    private struct Shown: Equatable {
        var phase: RecorderPhase, states: [StateID: Date], recent: [RecordingRow]
        var eventID, callName: String?
        var note: Phrase?, takeover: Takeover?
    }

    private var shown: Shown {
        Shown(
            phase: phase, states: states, recent: recent, eventID: eventID, callName: callName, note: recorderNote, takeover: recorderTakeover
        )
    }

    private var depth = 0
    private var lastShown: Shown?

    /// Tells the others once, when everything is in its place, and only if there is something to tell.
    private func change(_ edit: () -> Void) {
        if depth > 0 { return edit() }
        depth += 1
        edit()
        depth -= 1
        let now = shown
        if now == lastShown { return }
        lastShown = now
        onChange()
    }
}
