import IthildinKit
import PixelCore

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
        let sorted = shown.enumerated()
            .sorted { order($0.element) != order($1.element) ? order($0.element) > order($1.element) : $0.offset < $1.offset }
            .map(\.element)
        // The owner asks by voice: that must not close a card that waits for him, nor keep one from opening.
        guard sorted.contains(.hear), let card = sorted.last(where: \.spec.opensCard) else { return sorted }
        var others = sorted.filter { $0 != .hear }
        others.insert(.hear, at: (others.firstIndex(of: card) ?? -1) + 1)
        return others
    }

    /// Icons on the left and their values on the right, mirrored: the same part is at the same distance from the camera.
    public static func bar(_ visible: [StateID], content: (StateID) -> StateContent) -> BarLayout {
        var slots = Set<Int>()
        let hint = visible.first { $0.spec.part == .hint }
        let unique = visible.filter { $0 != hint && slots.insert($0.slot).inserted }
        let shown = unique.prefix(barLimit).sorted { $0.slot < $1.slot }
        // The hints have no icon beside the microphone of a meeting: it takes their colour. Alone it stands at the edge.
        let ownIcon = shown.contains { $0 == .rec || $0 == .call } ? nil : hint
        return BarLayout(
            overflow: unique.count - shown.count,
            icons: ((ownIcon.map { [$0] } ?? []) + shown.reversed()).map { id in
                let spec = id.spec, own = content(id)
                return BarIcon(
                    state: id, art: own.iconColor != nil && spec.art == .mic ? .hmic : spec.art, mode: own.artMode ?? spec.artMode,
                    size: spec.art == .crab ? 20 : 18, color: own.iconColor ?? spec.iconColor ?? spec.color
                )
            },
            values: (shown + (hint.map { content($0).mark == nil ? [] : [$0] } ?? [])).map { id in
                let value = content(id)
                return BarValue(
                    state: id, text: value.text, isBold: value.isBold,
                    mark: value.markIsForMain && id != visible.first ? nil : value.mark,
                    color: id == hint ? value.iconColor ?? id.spec.color : id.spec.color
                )
            }
        )
    }
}
