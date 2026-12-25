import IthildinKit
import PixelCore

/// What a state says on the right of the notch.
public struct StateContent: Equatable, Sendable {
    public var text: String?
    /// The text of the state that counts time is heavier.
    public var isBold: Bool
    public var mark: Mark?
    /// Shown only while the state is the main one.
    public var markIsForMain: Bool
    /// The mode of the icon when it depends on data, as the country of a flag does.
    public var artMode: String?
    /// The colours of the light, when they are not those of the state.
    public var lightColors: [RGBA]?
    public var progress: Double?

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

public struct BarIcon: Equatable, Sendable {
    public var state: StateID
    public var art: Art
    public var mode: String
    public var size: Double
    public var color: RGBA
}

public struct BarValue: Equatable, Sendable {
    public var state: StateID
    public var text: String?
    public var isBold: Bool
    public var mark: Mark?
    public var color: RGBA
}

/// The strip at the height of the menu bar, from left to right.
public struct BarLayout: Equatable, Sendable {
    /// States that had no room.
    public var overflow = 0
    public var icons: [BarIcon] = []
    public var values: [BarValue] = []

    public static let empty = BarLayout()
}

public enum Ordering {
    public static let barLimit = 3

    /// The states to show, the main one first.
    public static func visible(_ active: [StateID], _ settings: Settings) -> [StateID] {
        let inMeeting = active.contains(.rec) || active.contains(.call)
        func order(_ id: StateID) -> Int {
            if settings.quiet && id == .rec { return 85 }
            if settings.quiet && inMeeting && id == .call { return 82 }
            return id.spec.order
        }
        let shown = active.filter { id in id.spec.part.map(settings.enabledParts.contains) ?? false }
        // Equal ones keep their places.
        return shown.enumerated()
            .sorted { order($0.element) != order($1.element) ? order($0.element) > order($1.element) : $0.offset < $1.offset }
            .map(\.element)
    }

    /// Icons on the left and their values on the right, mirrored: the same part is at the same distance from the camera.
    public static func bar(_ visible: [StateID], content: (StateID) -> StateContent) -> BarLayout {
        var slots = Set<Int>()
        let unique = visible.filter { slots.insert($0.slot).inserted }
        let shown = unique.prefix(barLimit).sorted { $0.slot < $1.slot }
        return BarLayout(
            overflow: unique.count - shown.count,
            icons: shown.reversed().map { id in
                let spec = id.spec
                return BarIcon(
                    state: id, art: spec.art, mode: content(id).artMode ?? spec.artMode,
                    size: spec.art == .crab ? 20 : 18, color: spec.iconColor ?? spec.color
                )
            },
            values: shown.map { id in
                let value = content(id)
                return BarValue(
                    state: id, text: value.text, isBold: value.isBold,
                    mark: value.markIsForMain && id != visible.first ? nil : value.mark, color: id.spec.color
                )
            }
        )
    }
}
