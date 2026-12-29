import CalendarCore
import Foundation
import HintCore
import IthildinKit
import LightCore
import NotchCore
import RecorderCore

/// What the app was started for.
struct LaunchOptions: Equatable {
    enum Command: Equatable {
        case run
        case demo
        case snapshot(path: String)
        case bench(BenchCommand.Subject)
        /// The rest with the real services, in a home of its own only.
        case benchLive
    }

    struct Problem: Error, Equatable {
        var message: String
    }

    var command = Command.run
    /// The made-up day.
    var scene = DemoWorld.Scene()
    var settings = Settings()
    /// Nil leaves it to the states.
    var mode: NotchMode?
    /// The page of the settings to open, or to paint.
    var section: SettingsSection?
    var effectTab = EffectTab.all
    /// What is typed into the search of flags.
    var search = ""
    /// The text of a recording to open, or to paint, and which recording. Nil is the first one.
    var reader: RecordingText?
    var recording: String?
    /// Nothing is made up and nothing works, as in a build without services.
    var hasNoServices = false
    /// Which of the days above the calendar.
    var dayIndex = 0
    /// Which meeting of that day is chosen.
    var event: Int?
    /// For a picture: a flash in it.
    var burst: BurstEffect?
    /// How much of the answer to the pointer is there. Nil without a pointer.
    var hovering: Double?

    // Pictures only.
    /// In the open panel.
    var recordingsShown = ContentBuilder.recordingLimit
    var screenWidth = 1440.0
    var height: Double?
    /// Of the window with a text, or of the settings.
    var width: Double?
    var cameraWidth = 190.0
    var barHeight = 33.0
    var scale = 2.0
    var backdrop = "color"
    /// The moment of the picture: the phase of the light and, with a burst, the time since it began.
    var timeMs = 900.0
    var tick = 1

    static let usage = """
    Ithildin [--demo | --snapshot <file.png> | --bench | --bench-work | --bench-hover | --bench-live]
      --state <id,id>       states, the newest first: \(StateID.allCases.map(\.rawValue).joined(separator: " "))
      --mix <n>             several things at once, 1…\(DemoMix.all.count)
      --mode shut|card|full
      --now <hh:mm>         the time of the made-up day
      --calendar <style>    \(CalendarStyle.allCases.map(\.rawValue).joined(separator: " "))
      --day <n> --event <n> which day and which of its meetings is open, from 0
      --no-access, --no-events
      --lang en|ru
      --country <code>
      --settings \(SettingsSection.allCases.map(\.rawValue).joined(separator: "|"))
      --tab \(EffectTab.allCases.map(\.id).joined(separator: "|")), --find <country>
      --sessions \(DemoWorld.History.allCases.map(\.rawValue).joined(separator: "|"))
      --reader summary|transcript, --recording <id>, --no-sound
      --versions <model,model>  more transcripts of each: \(SpeechModel.allCases.map(\.rawValue).joined(separator: " "))
      --another \(DemoWorld.Another.allCases.map(\.rawValue).joined(separator: "|"))
      --recordings <n>      how many there are, 13 without it
      --my-voice <0…1>, --their-voice <0…1>  how loud they speak in a recording
      --giga downloading|failed  chosen, but not on this Mac yet
      --hints \(DemoHints.Look.allCases.map(\.rawValue).joined(separator: "|"))
      --hint-mode int|work
      --no-hooks, --old-programs, --failed-recordings, --no-services
      --zoom 1|1.4
      --work <effect>       the light of everything that lasts, "blink" too
      --hover, --burst <effect>, --reach c|n|e, --hovering [<part that has come, 0…1>]
    Pictures:
      --screen <width> --height <points> --notch <width>x<height> --scale <n>
      --backdrop color|dark|light|black|none|<hex>|<picture>
      --recordings-shown <n> as many as after clicks on the arrow under them
      --time <ms> --tick <n>, with --reader and --settings also --width <points>
    """

    init() {}

    init(arguments: [String], settings: Settings = Settings()) throws {
        self.settings = settings
        var reader = ArgumentReader(rest: arguments[...])
        var hasStates = false
        while let name = reader.next() {
            hasStates = hasStates || name == "--state" || name == "--mix"
            if name.hasPrefix("-NS") || name.hasPrefix("-Apple") {
                // Defaults the system or Xcode passes along.
                _ = reader.next()
                continue
            }
            if try readCommand(name, &reader) { continue }
            if try readScene(name, &reader) { continue }
            if try readSettings(name, &reader) { continue }
            if try readRecording(name, &reader) { continue }
            if try readHints(name, &reader) { continue }
            if try readPicture(name, &reader) { continue }
            throw Problem(message: "unknown option \(name)")
        }
        if let look = scene.hints, !hasStates {
            let minute = scene.minute
            scene.states = look.states
            scene.minute = minute == DemoWorld.Scene().minute ? DemoMix.minute(for: look.states) : minute
        }
        try checkPictureSize()
    }

    static let pictureTooLarge = Problem(
        message: "the picture is too large: a side may have up to \(Int(PixelSize.limit)) pixels, that is points times --scale"
    )

    /// Before anything is painted. An unknown height depends on the panel, which is kept within the same limit.
    func checkPictureSize() throws {
        let size = CGSize(width: max(screenWidth, width ?? 0), height: height ?? 1)
        if PixelSize(size, scale: scale) == nil { throw Self.pictureTooLarge }
        if PixelSize(CGSize(width: cameraWidth, height: barHeight), scale: scale) == nil { throw Self.pictureTooLarge }
    }

    private mutating func readCommand(_ name: String, _ reader: inout ArgumentReader) throws -> Bool {
        switch name {
        case "--demo": command = .demo
        case "--bench": command = .bench(.usual)
        case "--bench-work": command = .bench(.work)
        case "--bench-hover": command = .bench(.hover)
        case "--bench-live": command = .benchLive
        case "--snapshot": command = .snapshot(path: try reader.value(name))
        default: return false
        }
        return true
    }

    private mutating func readScene(_ name: String, _ reader: inout ArgumentReader) throws -> Bool {
        switch name {
        case "--state":
            scene.states = try reader.value(name).split(separator: ",").map { text in
                guard let state = StateID(rawValue: String(text)) else { throw Problem(message: "no state \(text)") }
                return state
            }
            scene.minute = DemoMix.minute(for: scene.states)
        case "--mix":
            let number = Int(try reader.number(name))
            guard DemoMix.all.indices.contains(number - 1) else { throw Problem(message: "--mix goes from 1 to \(DemoMix.all.count)") }
            scene = DemoWorld.Scene(DemoMix.all[number - 1])
        case "--now":
            let parts = try reader.value(name).split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else {
                throw Problem(message: "--now needs <hh:mm>")
            }
            scene.minute = parts[0] * 60 + parts[1]
        case "--mode": mode = try reader.choice(name) as NotchMode
        case "--calendar": settings.calendarStyle = try reader.choice(name)
        case "--day": dayIndex = Int(try reader.number(name, orZero: true))
        case "--event": event = Int(try reader.number(name, orZero: true))
        case "--no-access": scene.access = .denied
        case "--no-events": scene.isEmptyDay = true
        case "--work":
            let light: LastingLight = try reader.choice(name)
            for state in StateID.allCases where state.lasts { settings.effects[state].light = light }
        case "--hover": settings.hover = try reader.choice(name)
        case "--burst":
            let effect: BurstEffect = try reader.choice(name)
            (burst, settings.burst) = (effect, effect)
        case "--reach": settings.reach = try reader.choice(name)
        case "--hovering": hovering = try reader.share(name) ?? 1
        case "--country": scene.country = try reader.value(name).uppercased()
        default: return false
        }
        return true
    }

    private mutating func readSettings(_ name: String, _ reader: inout ArgumentReader) throws -> Bool {
        switch name {
        case "--settings": section = try reader.choice(name)
        case "--tab":
            let text = try reader.value(name)
            guard let tab = EffectTab.allCases.first(where: { $0.id == text }) else { throw Problem(message: "no tab \(text)") }
            effectTab = tab
        case "--find": search = try reader.value(name)
        case "--lang": settings.speak(try reader.value(name) == "ru" ? .ru : .en)
        case "--zoom":
            let zoom = try reader.number(name)
            guard Settings.zooms.contains(zoom) else { throw Problem(message: "--zoom is 1 or 1.4") }
            settings.zoom = zoom
        case "--no-hooks": scene.hasHooks = false
        case "--sessions": scene.history = try reader.choice(name)
        case "--old-programs": scene.hasOldPrograms = true
        case "--failed-recordings": scene.hasFailedRecordings = true
        case "--no-services": hasNoServices = true
        default: return false
        }
        return true
    }

    private mutating func readRecording(_ name: String, _ arguments: inout ArgumentReader) throws -> Bool {
        switch name {
        case "--reader": reader = try arguments.choice(name)
        case "--recording": recording = try arguments.value(name)
        case "--my-voice": scene.myVoice = try arguments.number(name, orZero: true, upTo: 1)
        case "--their-voice": scene.theirVoice = try arguments.number(name, orZero: true, upTo: 1)
        case "--no-sound": scene.hasNoSound = true
        case "--versions":
            scene.versions = try arguments.value(name).split(separator: ",").map { text in
                guard let model = SpeechModel(rawValue: String(text)) else { throw Problem(message: "no model \(text)") }
                return model
            }
        case "--giga":
            let states: [String: SpeechFilesState] = ["downloading": .downloading(42), "failed": .failed(nil)], text = try arguments.value(name)
            guard let state = states[text] else { throw Problem(message: "\(name): \(text) is neither downloading nor failed") }
            (scene.gigaFiles, settings.speechModel) = (state, .giga)
        case "--another": scene.another = try arguments.choice(name)
        case "--recordings": scene.recordings = Int(try arguments.number(name, orZero: true, upTo: 1000))
        case "--recordings-shown": recordingsShown = max(ContentBuilder.recordingLimit, Int(try arguments.number(name, upTo: 1000)))
        default: return false
        }
        return true
    }

    private mutating func readHints(_ name: String, _ reader: inout ArgumentReader) throws -> Bool {
        switch name {
        case "--hints": scene.hints = try reader.choice(name)
        case "--hint-mode": settings.hints.mode = try reader.choice(name)
        default: return false
        }
        return true
    }

    /// What the app begins with. A demo keeps to itself unless it has a home of its own.
    static func startingSettings(_ arguments: [String], home: HomeFolder, store: SettingsStore) -> Settings {
        let isMadeUp = !Set(arguments).isDisjoint(with: ["--demo", "--snapshot", "--bench", "--bench-work", "--bench-hover"])
        if isMadeUp && !home.isOverridden { return DemoWorld.settings }
        return store.load() ?? (isMadeUp ? DemoWorld.settings : Settings())
    }

    /// Whether the real services run.
    var isLive: Bool { command == .run && !hasNoServices || command == .benchLive }

    /// Whether what is changed in the window outlives the app.
    func keepsSettings(home: HomeFolder) -> Bool { command == .run || command == .demo && home.isOverridden }

    private mutating func readPicture(_ name: String, _ reader: inout ArgumentReader) throws -> Bool {
        switch name {
        case "--screen": screenWidth = try reader.number(name, upTo: 8000)
        case "--width": width = try reader.number(name, upTo: 8000)
        case "--height": height = try reader.number(name, upTo: 8000)
        case "--scale": scale = try reader.number(name, upTo: 4)
        case "--time": timeMs = try reader.number(name, orZero: true)
        case "--tick": tick = Int(try reader.number(name, orZero: true))
        case "--backdrop": backdrop = try reader.value(name)
        case "--notch":
            let sides = try reader.value(name).split(separator: "x").compactMap { Double($0) }
            guard sides.count == 2, (1...1000).contains(sides[0]), (1...200).contains(sides[1]) else {
                throw Problem(message: "--notch needs <width>x<height>, up to 1000x200")
            }
            (cameraWidth, barHeight) = (sides[0], sides[1])
        default: return false
        }
        return true
    }

    /// Days from today of the chosen tab.
    @MainActor
    func dayOffset(_ model: IslandModel) -> Int {
        let states = model.services.states, offsets = DayTabs.offsets(today: states.now, calendar: states.calendar)
        return offsets.indices.contains(dayIndex) ? offsets[dayIndex] : 0
    }

    @MainActor
    func recordingID(_ model: IslandModel) -> String? { recording ?? model.services.recorder.recent.first?.id }

    @MainActor
    func selectedEvent(_ model: IslandModel) -> String? {
        let events = model.builder.schedule(dayOffset: dayOffset(model)).events
        return event.flatMap { events.indices.contains($0) ? events[$0].id : nil }
    }
}

private struct ArgumentReader {
    var rest: ArraySlice<String>

    mutating func next() -> String? { rest.popFirst() }

    mutating func value(_ name: String) throws -> String {
        guard let value = rest.popFirst(), !value.hasPrefix("--") else {
            throw LaunchOptions.Problem(message: "\(name) needs a value")
        }
        return value
    }

    mutating func number(_ name: String, orZero: Bool = false, upTo limit: Double = 1e9) throws -> Double {
        let text = try value(name)
        guard let number = Double(text), number.isFinite, number > 0 || orZero && number == 0, number <= limit else {
            throw LaunchOptions.Problem(message: "\(name): \(text) will not do")
        }
        return number
    }

    /// From 0 to 1, nil when no number follows.
    mutating func share(_ name: String) throws -> Double? {
        if rest.first.flatMap(Double.init) == nil { return nil }
        return try number(name, orZero: true, upTo: 1)
    }

    mutating func choice<T: RawRepresentable & CaseIterable>(_ name: String) throws -> T where T.RawValue == String {
        let text = try value(name)
        guard let found = T(rawValue: text) else {
            let all = T.allCases.map(\.rawValue).joined(separator: ", ")
            throw LaunchOptions.Problem(message: "\(name): \(text) is not one of \(all)")
        }
        return found
    }
}
