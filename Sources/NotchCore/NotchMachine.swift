extension Settings {
    /// Whether this state gets to the notch as itself: its part is on, and nothing else takes its place.
    public func shows(_ state: StateID) -> Bool { Ordering.visible(NotchMachine.accepted([state], self), self) == [state] }
}

/// How the notch stands right now.
public struct Presentation: Equatable, Sendable {
    public var mode = NotchMode.shut
    /// Opened by a click: stays until it is closed by hand.
    public var isPinned = false
    /// The pointer is on the closed notch.
    public var isHovering = false
    /// Closed by hand under the pointer: does not open again until the pointer leaves.
    public var isBlocked = false
    /// What is left of the time of the card. Zero when it has none.
    public var cardSecondsLeft = 0

    public init() {}
}

public enum NotchInput: Equatable, Sendable {
    case pointerEntered, pointerExited, hoverDelayElapsed, leaveDelayElapsed
    /// A click on the closed notch or on the strip of the open one.
    case barClicked
    /// A click on something inside the open panel.
    case panelInteraction
    case outsideClicked, escape
    /// Another program has taken the keyboard, so Esc would not get here any more.
    case focusLost
    /// "Dismiss" in the card.
    case dismiss
    /// The states have changed, the newest first. `byUser`: the owner has just pressed a button that led to it.
    case activity([StateID], byUser: Bool)
    /// A state that is on already has come once more from somebody else.
    case repeated(StateID)
    /// The owner has a question of his own in the field of the panel: no card may take it away.
    case typing(Bool)
    /// Another second has passed. Needed only while `wantsSeconds`.
    case second
    /// Opened or closed by a command, for the demo and the settings.
    case present(NotchMode)
    /// The answer to the pointer without a pointer, for the settings.
    case showHint(Bool)
}

public enum NotchTimer: Equatable, Sendable {
    case hover, leave

    public var delayMs: Int { self == .hover ? 260 : 280 }
}

public enum NotchEffect: Equatable, Sendable {
    case schedule(NotchTimer), cancel(NotchTimer)
    /// Light up.
    case fire(count: Int, StateID)
    /// The card has waited long enough. The state has to give way to `next`.
    case timeout(StateID, next: StateID?)
}

/// Everything about opening, closing and lighting up. Knows no clock and no screen.
public struct NotchMachine: Sendable {
    public private(set) var presentation = Presentation()
    public private(set) var active: [StateID] = [.idle]
    /// The states to show, the main one first.
    public private(set) var visible: [StateID] = []
    private var isPointerInside = false, isTyping = false
    private var secondsAsMain = 0

    public init() {}

    public var main: StateID { visible.first ?? .idle }

    /// Whether `second` has anything to do.
    public var wantsSeconds: Bool {
        main.spec.repeatSeconds != nil || presentation.mode == .card && main.spec.cardSeconds != nil
    }

    public mutating func handle(_ input: NotchInput, settings: Settings) -> [NotchEffect] {
        switch input {
        case .pointerEntered, .pointerExited: return movePointer(isInside: input == .pointerEntered, opensOn: settings.opensOn)
        case .hoverDelayElapsed, .leaveDelayElapsed: return waited(for: input == .hoverDelayElapsed ? .hover : .leave)
        case .barClicked: return clickBar()
        case .panelInteraction:
            if presentation.mode != .shut { presentation.isPinned = true }
            return [.cancel(.leave)]
        case .outsideClicked, .focusLost:
            if input == .outsideClicked ? presentation.mode == .full : presentation.isPinned { close() }
            return []
        case .escape, .dismiss:
            if presentation.mode != .shut { closeByHand() }
            return [.cancel(.hover), .cancel(.leave)]
        case .present, .showHint: return obey(input)
        case .activity(let states, let byUser): return show(states, byUser: byUser, settings: settings)
        case .repeated(let state): return welcome(again: state, settings: settings)
        case .typing(let isOn):
            isTyping = isOn
            return []
        case .second: return passSecond()
        }
    }

    // MARK: - The pointer

    private mutating func movePointer(isInside: Bool, opensOn: OpenMode) -> [NotchEffect] {
        isPointerInside = isInside
        if isInside {
            if presentation.isBlocked || presentation.mode != .shut { return [.cancel(.leave)] }
            presentation.isHovering = true
            return [.cancel(.leave)] + (opensOn == .hover ? [.schedule(.hover)] : [])
        }
        presentation.isBlocked = false
        presentation.isHovering = false
        let closes = presentation.mode == .full && !presentation.isPinned
        return [.cancel(.hover)] + (closes ? [.schedule(.leave)] : [])
    }

    private mutating func waited(for timer: NotchTimer) -> [NotchEffect] {
        switch timer {
        case .hover: if presentation.isHovering && presentation.mode == .shut { open(.full) }
        case .leave: if presentation.mode == .full && !presentation.isPinned && !isPointerInside { close() }
        }
        return []
    }

    private mutating func clickBar() -> [NotchEffect] {
        if presentation.mode == .shut || presentation.mode == .full && !presentation.isPinned {
            open(.full)
            presentation.isPinned = true
        } else {
            closeByHand()
        }
        return [.cancel(.hover), .cancel(.leave)]
    }

    /// The demo and the settings move the notch without a pointer.
    private mutating func obey(_ input: NotchInput) -> [NotchEffect] {
        if case .present(let mode) = input {
            if mode == .shut { close() } else { open(mode) }
            if mode == .card { presentation.cardSecondsLeft = main.spec.cardSeconds ?? 0 }
        } else if case .showHint(let isOn) = input {
            if isOn && presentation.mode != .shut { close() }
            if !isPointerInside { presentation.isHovering = isOn }
        }
        return [.cancel(.hover), .cancel(.leave)]
    }

    // MARK: - States

    /// What the settings make of the states.
    static func accepted(_ states: [StateID], _ settings: Settings) -> [StateID] {
        var states = states.map { id in
            if id == .offer && !settings.offersToRecord { return StateID.call }
            return id
        }
        if settings.isSyncPaused { states.removeAll { $0.spec.part == .mirror } }
        if !settings.tellsAboutCountry { states.removeAll { $0 == .flag } }
        return states.isEmpty ? [.idle] : states
    }

    private mutating func show(_ states: [StateID], byUser: Bool, settings: Settings) -> [NotchEffect] {
        let before = active, mainBefore = main
        active = Self.accepted(states, settings)
        visible = Ordering.visible(active, settings)

        var effects: [NotchEffect] = []
        if main != mainBefore || byUser {
            secondsAsMain = 0
            presentation.cardSecondsLeft = main.spec.cardSeconds ?? 0
            if main.spec.opensCard && !(isTyping && presentation.mode == .full) && (main != .ask || settings.opensWhenAsked) {
                open(.card)
                effects += [.cancel(.hover), .cancel(.leave)]
            } else if byUser {
                closeByHand()
            } else if presentation.mode == .card || presentation.mode == .full && !presentation.isPinned && !isPointerInside {
                // The card belonged to what was the main one. An open panel stays under the eyes of the owner.
                close()
            }
        }
        if let news = active.first, !before.contains(news), let part = news.spec.part, settings.enabledParts.contains(part),
           settings.burstCount(of: news) > 0, news != .done || settings.lightsUpWhenDone,
           // He has joined in the last minute: that is no news.
           news != .soon || !before.contains(.last) {
            effects.append(.fire(count: main == news ? settings.burstCount(of: news) : 1, news))
        }
        return effects
    }

    /// The card opens again, but an open panel stays as it is.
    private mutating func welcome(again state: StateID, settings: Settings) -> [NotchEffect] {
        guard active.contains(state), let part = state.spec.part, settings.enabledParts.contains(part) else { return [] }
        var effects: [NotchEffect] = []
        if main == state {
            secondsAsMain = 0
            if presentation.mode != .full && state.spec.opensCard && (state != .ask || settings.opensWhenAsked) {
                presentation.cardSecondsLeft = state.spec.cardSeconds ?? 0
                open(.card)
                effects += [.cancel(.hover), .cancel(.leave)]
            }
        }
        let count = settings.burstCount(of: state)
        if count > 0 { effects.append(.fire(count: main == state ? count : 1, state)) }
        return effects
    }

    private mutating func passSecond() -> [NotchEffect] {
        let main = main
        if presentation.mode == .card && main.spec.cardSeconds != nil {
            presentation.cardSecondsLeft -= 1
            if presentation.cardSecondsLeft <= 0 {
                close()
                return [.timeout(main, next: main.spec.onTimeout)]
            }
        }
        secondsAsMain += 1
        guard let pause = main.spec.repeatSeconds, secondsAsMain % pause == 0 else { return [] }
        return [.fire(count: 1, main)]
    }

    // MARK: - Modes

    private mutating func open(_ mode: NotchMode) {
        presentation.mode = mode
        presentation.isHovering = false
        presentation.isPinned = false
    }

    private mutating func close() {
        // What is typed waits in the field, but nobody is typing any more.
        isTyping = false
        presentation.mode = .shut
        presentation.isHovering = false
        presentation.isPinned = false
    }

    private mutating func closeByHand() {
        presentation.isBlocked = isPointerInside
        close()
    }
}
