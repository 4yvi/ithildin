import Foundation
import IthildinKit
import LightCore
import NotchCore

/// What the app was started for.
struct LaunchOptions: Equatable {
    enum Command: Equatable {
        case run
        case demo
        case snapshot(path: String)
        case bench(isAboutWork: Bool)
    }

    struct Problem: Error, Equatable {
        var message: String
    }

    var command = Command.run
    var states: [StateID] = [.idle]
    var mode = NotchMode.shut
    var country = "NL"
    var work = WorkEffect.spark
    var hover = HoverEffect.grow
    /// Nil leaves it to the event.
    var burst: BurstEffect?
    var reach = Reach.edge
    var isHovering = false

    // Pictures only.
    var screenWidth = 1440.0
    var height: Double?
    var cameraWidth = 190.0
    var barHeight = 33.0
    var scale = 2.0
    var backdrop = "color"
    /// The moment of the picture: the phase of the light and, with a burst, the time since it began.
    var timeMs = 900.0
    var tick = 1

    static let usage = """
    Ithildin [--demo | --snapshot <file.png> | --bench | --bench-work]
      --state <id,id>       states, the newest first: \(StateID.allCases.map(\.rawValue).joined(separator: " "))
      --mode shut|card|full
      --country <code>      for the state "flag"
      --work, --hover, --burst <effect>, --reach c|n|e, --hovering
    Pictures:
      --screen <width> --height <points> --notch <width>x<height> --scale <n>
      --backdrop color|dark|light|black|none|<hex>|<picture>
      --time <ms> --tick <n>
    """

    init() {}

    init(arguments: [String]) throws {
        var reader = ArgumentReader(rest: arguments[...])
        while let name = reader.next() {
            if name.hasPrefix("-NS") || name.hasPrefix("-Apple") {
                // Defaults the system or Xcode passes along.
                _ = reader.next()
                continue
            }
            if try readCommand(name, &reader) { continue }
            if try readScene(name, &reader) { continue }
            if try readPicture(name, &reader) { continue }
            throw Problem(message: "unknown option \(name)")
        }
    }

    private mutating func readCommand(_ name: String, _ reader: inout ArgumentReader) throws -> Bool {
        switch name {
        case "--demo": command = .demo
        case "--bench": command = .bench(isAboutWork: false)
        case "--bench-work": command = .bench(isAboutWork: true)
        case "--snapshot": command = .snapshot(path: try reader.value(name))
        default: return false
        }
        return true
    }

    private mutating func readScene(_ name: String, _ reader: inout ArgumentReader) throws -> Bool {
        switch name {
        case "--state":
            states = try reader.value(name).split(separator: ",").map { text in
                guard let state = StateID(rawValue: String(text)) else { throw Problem(message: "no state \(text)") }
                return state
            }
        case "--mode": mode = try reader.choice(name)
        case "--work": work = try reader.choice(name)
        case "--hover": hover = try reader.choice(name)
        case "--burst": burst = try reader.choice(name) as BurstEffect
        case "--reach": reach = try reader.choice(name)
        case "--hovering": isHovering = true
        case "--country": country = try reader.value(name).uppercased()
        default: return false
        }
        return true
    }

    private mutating func readPicture(_ name: String, _ reader: inout ArgumentReader) throws -> Bool {
        switch name {
        case "--screen": screenWidth = try reader.number(name)
        case "--height": height = try reader.number(name)
        case "--scale": scale = try reader.number(name)
        case "--time": timeMs = try reader.number(name, orZero: true)
        case "--tick": tick = Int(try reader.number(name, orZero: true))
        case "--backdrop": backdrop = try reader.value(name)
        case "--notch":
            let sides = try reader.value(name).split(separator: "x").compactMap { Double($0) }
            guard sides.count == 2, sides.allSatisfy({ $0 > 0 }) else {
                throw Problem(message: "--notch needs <width>x<height>")
            }
            (cameraWidth, barHeight) = (sides[0], sides[1])
        default: return false
        }
        return true
    }

    var lightSettings: LightSettings {
        var settings = LightSettings()
        settings.work = work
        settings.hover = hover
        settings.reach = reach
        return settings
    }

    func content(of state: StateID) -> StateContent { DemoContent.content(of: state, among: states, country: country) }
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

    mutating func number(_ name: String, orZero: Bool = false) throws -> Double {
        let text = try value(name)
        guard let number = Double(text), number.isFinite, number > 0 || orZero && number == 0 else {
            throw LaunchOptions.Problem(message: "\(name): \(text) will not do")
        }
        return number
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
