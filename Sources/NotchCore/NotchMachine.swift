/// How the notch stands right now.
public struct Presentation: Equatable, Sendable {
    public var mode = NotchMode.shut
    /// Opened by a click: stays until it is closed by hand.
    public var isPinned = false
    /// The pointer is on the closed notch.
    public var isHovering = false
    /// Closed by hand under the pointer: does not open again until the pointer leaves.
    public var isBlocked = false

    public init() {}
}

public enum NotchInput: Equatable, Sendable {
    case pointerEntered, pointerExited, hoverDelayElapsed, leaveDelayElapsed
    /// A click on the closed notch or on the strip of the open one.
    case barClicked
    /// A click on something inside the open panel.
    case panelInteraction
    case outsideClicked, escape
    /// Opened or closed by an event, not by the pointer.
    case present(NotchMode)
}

public enum NotchTimer: Equatable, Sendable {
    case hover, leave

    public var delayMs: Int { self == .hover ? 260 : 280 }
}

public enum NotchEffect: Equatable, Sendable {
    case schedule(NotchTimer), cancel(NotchTimer)
}

/// Opening and closing by pointer, click and key.
public struct NotchMachine: Sendable {
    public private(set) var presentation = Presentation()
    private var isPointerInside = false

    public init() {}

    public mutating func handle(_ input: NotchInput, settings: Settings) -> [NotchEffect] {
        switch input {
        case .pointerEntered:
            isPointerInside = true
            if presentation.isBlocked || presentation.mode != .shut { return [.cancel(.leave)] }
            presentation.isHovering = true
            return [.cancel(.leave)] + (settings.opensOnHover ? [.schedule(.hover)] : [])
        case .pointerExited:
            isPointerInside = false
            presentation.isBlocked = false
            presentation.isHovering = false
            let closes = presentation.mode == .full && !presentation.isPinned
            return [.cancel(.hover)] + (closes ? [.schedule(.leave)] : [])
        case .hoverDelayElapsed:
            if presentation.isHovering && presentation.mode == .shut { open(.full) }
            return []
        case .leaveDelayElapsed:
            if presentation.mode == .full && !presentation.isPinned && !isPointerInside { close() }
            return []
        case .barClicked:
            if presentation.mode == .shut || presentation.mode == .full && !presentation.isPinned {
                open(.full)
                presentation.isPinned = true
            } else {
                presentation.isBlocked = isPointerInside
                close()
            }
            return [.cancel(.hover), .cancel(.leave)]
        case .panelInteraction:
            if presentation.mode != .shut { presentation.isPinned = true }
            return [.cancel(.leave)]
        case .outsideClicked:
            if presentation.mode == .full { close() }
            return []
        case .escape:
            if presentation.mode != .shut {
                presentation.isBlocked = isPointerInside
                close()
            }
            return [.cancel(.hover), .cancel(.leave)]
        case .present(let mode):
            if mode == .shut { close() } else { open(mode) }
            return [.cancel(.hover), .cancel(.leave)]
        }
    }

    private mutating func open(_ mode: NotchMode) {
        presentation.mode = mode
        presentation.isHovering = false
        presentation.isPinned = false
    }

    private mutating func close() {
        presentation.mode = .shut
        presentation.isHovering = false
        presentation.isPinned = false
    }
}
