import Foundation

/// The settings of the programs this one takes the place of. They are only read.
public enum Migration {
    /// What CalMirror has kept in its defaults. What it has not kept has the value CalMirror itself would use.
    /// - Parameter isRussian: the first language of the system, CalMirror names its blocks by it.
    public static func calMirror(_ kept: [String: Any], isRussian: Bool, into settings: inout Settings) {
        func text(_ key: String) -> String { kept[key] as? String ?? "" }
        func flag(_ key: String, _ usual: Bool) -> Bool { kept[key] as? Bool ?? usual }
        settings.personalCalendarID = text("personalID")
        settings.workCalendarID = text("corpID")
        settings.mirrorsPersonalToWork = flag("personalToCorp", true)
        settings.mirrorsWorkToPersonal = flag("corpToPersonal", true)
        settings.skipsAllDay = flag("skipAllDay", true)
        settings.skipsFree = flag("skipFree", true)
        settings.isSyncPaused = flag("paused", false)
        settings.blockTitle = text("blockTitle").isEmpty ? Phrase.busy(isRussian ? .ru : .en) : text("blockTitle")
        settings.keepsBlockTitle = true
        settings.excludedWords = text("excludeKeywords")
    }
}
