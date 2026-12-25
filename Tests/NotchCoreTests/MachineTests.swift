import Testing
@testable import NotchCore

private func machine(_ inputs: NotchInput..., settings: Settings = Settings()) -> NotchMachine {
    var machine = NotchMachine()
    for input in inputs { _ = machine.handle(input, settings: settings) }
    return machine
}

@Test func opensUnderAPatientPointer() {
    var machine = NotchMachine()
    #expect(machine.handle(.pointerEntered, settings: Settings()) == [.cancel(.leave), .schedule(.hover)])
    #expect(machine.presentation.isHovering && machine.presentation.mode == .shut)
    _ = machine.handle(.hoverDelayElapsed, settings: Settings())
    #expect(machine.presentation.mode == .full && !machine.presentation.isPinned && !machine.presentation.isHovering)
    #expect(machine.handle(.pointerExited, settings: Settings()) == [.cancel(.hover), .schedule(.leave)])
    _ = machine.handle(.leaveDelayElapsed, settings: Settings())
    #expect(machine.presentation.mode == .shut)
}

@Test func onlyAnswersWhenAClickIsAskedFor() {
    var settings = Settings()
    settings.opensOnHover = false
    var machine = NotchMachine()
    #expect(machine.handle(.pointerEntered, settings: settings) == [.cancel(.leave)])
    #expect(machine.presentation.isHovering)
}

@Test func aClickPins() {
    #expect(machine(.pointerEntered, .barClicked).presentation.isPinned)
    let pinned = machine(.pointerEntered, .hoverDelayElapsed, .barClicked, .pointerExited, .leaveDelayElapsed)
    #expect(pinned.presentation.mode == .full)
    #expect(machine(.pointerEntered, .barClicked, .outsideClicked).presentation.mode == .shut)
}

@Test func closedByHandStaysClosedUntilThePointerLeaves() {
    var closed = machine(.pointerEntered, .barClicked, .barClicked)
    #expect(closed.presentation.mode == .shut && closed.presentation.isBlocked)
    _ = closed.handle(.pointerEntered, settings: Settings())
    #expect(!closed.presentation.isHovering)
    _ = closed.handle(.pointerExited, settings: Settings())
    _ = closed.handle(.pointerEntered, settings: Settings())
    #expect(closed.presentation.isHovering)
    #expect(machine(.pointerEntered, .barClicked, .escape).presentation.isBlocked)
}

@Test func returningPointerKeepsThePanel() {
    let back = machine(.pointerEntered, .hoverDelayElapsed, .pointerExited, .pointerEntered, .leaveDelayElapsed)
    #expect(back.presentation.mode == .full)
}

@Test func aCardStaysWithoutThePointer() {
    let card = machine(.present(.card), .pointerEntered, .pointerExited, .leaveDelayElapsed)
    #expect(card.presentation.mode == .card)
    #expect(machine(.present(.card), .barClicked).presentation.mode == .shut)
}
