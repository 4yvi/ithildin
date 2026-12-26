import AppKit
import Testing
@testable import Ithildin
@testable import NotchCore

/// The open panel of a made-up day with so many recordings.
@MainActor
private struct Desk {
    let panel: PanelHost, model: IslandModel
    var limit = 2000.0

    init(_ count: Int, limit: Double = 2000) {
        var scene = DemoWorld.Scene()
        (scene.recordings, scene.isFrozen, scene.history) = (count, true, .many)
        model = IslandModel(services: DemoWorld(scene).services)
        panel = PanelHost(model: model)
        self.limit = limit
        let desk = self
        panel.onInteraction = { _ = desk.show() }
        _ = show()
    }

    /// Returns the height of the panel.
    func show(_ mode: NotchMode = .full) -> Double {
        var presentation = Presentation()
        presentation.mode = mode
        panel.update(presentation, visible: [])
        return mode == .shut ? 0 : panel.height(mode: mode, width: 590, limit: limit)
    }

    /// Clicks on the arrow and tells how many recordings are asked for.
    func click() -> Int {
        panel.actions.toggleRecordings()
        return panel.recordingsShown
    }

    var hidden: Int { model.builder.newest(panel.recordingsShown).hidden }
}

/// Five more with every click, then only the latest again. A panel that opens anew begins with three.
@MainActor
@Test func theRecordingsComeByFives() {
    let desk = Desk(15), closed = desk.show()
    #expect(desk.click() == 8 && desk.hidden == 7)
    #expect(desk.show() == closed + 5 * RecordingsList.rowHeight)
    #expect(desk.click() == 13 && desk.hidden == 2)
    #expect(desk.click() == 18 && desk.hidden == 0)
    #expect(desk.show() == closed + 12 * RecordingsList.rowHeight)
    #expect(desk.click() == 3 && desk.show() == closed)
    #expect(desk.click() == 8)
    _ = desk.show(.shut)
    #expect(desk.show() == closed && desk.panel.recordingsShown == 3)
}

/// The arrow has nothing to do with three recordings, and takes no room.
@MainActor
@Test func threeRecordingsHaveNoArrow() {
    #expect(Desk(3).hidden == 0 && Desk(4).hidden == 1)
    #expect(Desk(4).show() == Desk(3).show() + 25)
}

/// On a low screen only the list is scrolled, and the new ones are in sight at once.
@MainActor
@Test func theListGivesWayOnALowScreen() {
    let height = Desk(23).show() + 100, desk = Desk(23, limit: height)
    for first in [3.0, 8, 13, 18] {
        _ = desk.click()
        #expect(desk.show() <= height)
        let seen = desk.panel.list.offset...(desk.panel.list.offset + 202)
        #expect(seen.contains(first * RecordingsList.rowHeight) && seen.contains((first + 1) * RecordingsList.rowHeight))
    }
    #expect(desk.panel.list.offset == desk.panel.list.limit && desk.panel.list.limit > 0)
    _ = desk.click()
    #expect(desk.panel.list.offset == 0 && desk.panel.list.limit == 0)
}
