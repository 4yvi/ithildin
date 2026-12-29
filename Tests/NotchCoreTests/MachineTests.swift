import Testing
@testable import NotchCore

/// Most of these are about a panel that opens on hover.
private let hovering: Settings = {
    var settings = Settings()
    settings.opensOn = .hover
    return settings
}()

private func machine(_ inputs: NotchInput..., settings: Settings = hovering) -> NotchMachine {
    var machine = NotchMachine()
    for input in inputs { _ = machine.handle(input, settings: settings) }
    return machine
}

@Test func opensUnderAPatientPointer() {
    var machine = NotchMachine()
    #expect(machine.handle(.pointerEntered, settings: hovering) == [.cancel(.leave), .schedule(.hover)])
    #expect(machine.presentation.isHovering && machine.presentation.mode == .shut)
    _ = machine.handle(.hoverDelayElapsed, settings: hovering)
    #expect(machine.presentation.mode == .full && !machine.presentation.isPinned && !machine.presentation.isHovering)
    #expect(machine.handle(.pointerExited, settings: hovering) == [.cancel(.hover), .schedule(.leave)])
    _ = machine.handle(.leaveDelayElapsed, settings: hovering)
    #expect(machine.presentation.mode == .shut)
}

@Test func onlyAnswersWhenAClickIsAskedFor() {
    var settings = Settings()
    settings.opensOn = .click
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
    _ = closed.handle(.pointerEntered, settings: hovering)
    #expect(!closed.presentation.isHovering)
    _ = closed.handle(.pointerExited, settings: hovering)
    _ = closed.handle(.pointerEntered, settings: hovering)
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

@Test func aCardOfAnEventWaitsThirtySeconds() {
    var offer = machine(.activity([.offer], byUser: false))
    #expect(offer.presentation.mode == .card && offer.presentation.cardSecondsLeft == 30 && offer.wantsSeconds)
    var fired = 0
    for _ in 1..<30 { fired += offer.handle(.second, settings: hovering).count }
    // A flash every five seconds.
    #expect(fired == 5 && offer.presentation.cardSecondsLeft == 1)
    #expect(offer.handle(.second, settings: hovering) == [.timeout(.offer, next: .call)])
    #expect(offer.presentation.mode == .shut)
}

@Test func theTimeRunsOnlyInTheCard() {
    var offer = machine(.activity([.offer], byUser: false), .dismiss)
    #expect(offer.presentation.mode == .shut)
    for _ in 1...100 { #expect(!offer.handle(.second, settings: hovering).contains(.timeout(.offer, next: .call))) }
    #expect(offer.presentation.cardSecondsLeft == 30)
}

@Test func aQuestionFlashesUntilItIsAnswered() {
    var ask = machine(.activity([.ask], byUser: false), .dismiss)
    let flashes = (1...12).map { _ in ask.handle(.second, settings: hovering) }
    #expect(flashes.enumerated().allSatisfy { ($0.offset + 1) % 4 == 0 ? $0.element == [.fire(count: 1, .ask)] : $0.element.isEmpty })
    _ = ask.handle(.activity([.work], byUser: true), settings: hovering)
    #expect(!ask.wantsSeconds)
}

@Test func onlyTheMainStateOpensTheCard() {
    #expect(machine(.activity([.ask], byUser: false)).presentation.mode == .card)
    // During a recording the question waits.
    var quiet = machine(.activity([.rec], byUser: false))
    #expect(quiet.handle(.activity([.ask, .rec], byUser: false), settings: hovering) == [.fire(count: 1, .ask)])
    #expect(quiet.presentation.mode == .shut)
    var settings = Settings()
    settings.opensWhenAsked = false
    #expect(machine(.activity([.ask], byUser: false), settings: settings).presentation.mode == .shut)
}

@Test func oldNewsDoNotComeBack() {
    // Dismissed, then something less important begins and ends.
    var ready = machine(.activity([.ready], byUser: false), .dismiss)
    #expect(ready.handle(.activity([.work, .ready], byUser: false), settings: hovering).isEmpty)
    #expect(ready.presentation.mode == .shut)
    #expect(ready.handle(.activity([.ready], byUser: false), settings: hovering).isEmpty)
    #expect(ready.presentation.mode == .shut)
}

@Test func anAnswerClosesThePanelUntilThePointerLeaves() {
    let answered = machine(.pointerEntered, .activity([.ask], byUser: false), .activity([.work], byUser: true), .pointerEntered)
    #expect(answered.presentation.mode == .shut && answered.presentation.isBlocked && !answered.presentation.isHovering)
}

@Test func newsDoNotTakeAnOpenPanelAway() {
    let pinned = machine(.barClicked, .activity([.done], byUser: false))
    #expect(pinned.presentation.mode == .full && pinned.presentation.isPinned)
    let hovered = machine(.pointerEntered, .hoverDelayElapsed, .activity([.done], byUser: false))
    #expect(hovered.presentation.mode == .full)
    // A question is different.
    #expect(machine(.barClicked, .activity([.offer], byUser: false)).presentation.mode == .card)
    // But not while the owner types one of his own.
    #expect(machine(.barClicked, .typing(true), .activity([.offer], byUser: false)).presentation.mode == .full)
    #expect(machine(.barClicked, .typing(true), .typing(false), .activity([.offer], byUser: false)).presentation.mode == .card)
}

@Test func settingsChangeTheStates() {
    var settings = Settings()
    settings.offersToRecord = false
    settings.isSyncPaused = true
    #expect(NotchMachine.accepted([.offer, .sync, .work], settings) == [.call, .work])
    #expect(NotchMachine.accepted([.synced], settings) == [.idle])
}

/// Without the keyboard Esc would not reach the panel, so a pinned one closes. An unpinned one never had the keyboard.
@Test func losingTheKeyboardClosesOnlyAPinnedPanel() {
    var machine = NotchMachine()
    _ = machine.handle(.barClicked, settings: hovering)
    #expect(machine.presentation.isPinned && machine.presentation.mode == .full)
    _ = machine.handle(.focusLost, settings: hovering)
    #expect(machine.presentation.mode == .shut && !machine.presentation.isPinned)
    _ = machine.handle(.present(.card), settings: hovering)
    _ = machine.handle(.focusLost, settings: hovering)
    #expect(machine.presentation.mode == .card)
}

/// The settings show the hint without a pointer. Only a shut notch can hint, so an open one is shut.
@Test func theHintCanBeShownFromTheSettings() {
    #expect(machine(.showHint(true)).presentation.isHovering)
    #expect(!machine(.showHint(true), .showHint(false)).presentation.isHovering)
    #expect(machine(.present(.full), .showHint(true)).presentation.mode == .shut)
}

/// Another session asks while the first one waits.
@Test func aSecondQuestionOpensTheCardAgain() {
    var ask = machine(.activity([.ask], byUser: false), .dismiss)
    #expect(ask.presentation.mode == .shut)
    #expect(ask.handle(.repeated(.ask), settings: hovering).last == .fire(count: StateID.ask.spec.bursts, .ask))
    #expect(ask.presentation.mode == .card)
    // During a recording it only lights up.
    var quiet = machine(.activity([.ask, .rec], byUser: false))
    #expect(quiet.handle(.repeated(.ask), settings: hovering) == [.fire(count: 1, .ask)] && quiet.presentation.mode == .shut)
    // An open panel stays.
    var open = machine(.activity([.ask], byUser: false), .dismiss, .barClicked)
    _ = open.handle(.repeated(.ask), settings: hovering)
    #expect(open.presentation.mode == .full && open.presentation.isPinned)
    var settings = Settings()
    settings.enabledParts.remove(.claude)
    #expect(machine(.activity([.ask], byUser: false), settings: settings).presentation.mode == .shut)
    var off = machine(.activity([.ask], byUser: false), settings: settings)
    #expect(off.handle(.repeated(.ask), settings: settings).isEmpty)
}

/// Whoever joins in the last minute needs no other light, the beginning is news.
@Test func joiningIsNoNews() {
    var machine = NotchMachine()
    _ = machine.handle(.activity([.last], byUser: false), settings: Settings())
    #expect(machine.handle(.activity([.soon], byUser: false), settings: Settings()).isEmpty)
    _ = machine.handle(.activity([.last], byUser: false), settings: Settings())
    #expect(machine.handle(.activity([.begun], byUser: false), settings: Settings()) == [.fire(count: 1, .begun)])
}
