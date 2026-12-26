import Foundation

/// The programs that usually host calls. Browsers are among them because Google Meet and the like run in a tab.
public enum CallApps {
    /// The names stand for a meeting that is not in the calendar.
    static let names: [String: String] = [
        "us.zoom.xos": "Zoom",
        "com.microsoft.teams": "Microsoft Teams",
        "com.microsoft.teams2": "Microsoft Teams",
        "com.tinyspeck.slackmacgap": "Slack",
        "ru.keepcoder.Telegram": "Telegram",
        "org.telegram.desktop": "Telegram",
        "com.apple.FaceTime": "FaceTime",
        "com.cisco.webexmeetingsapp": "Webex",
        "com.cisco.webex.meetings": "Webex",
        "com.hnc.Discord": "Discord",
        "com.skype.skype": "Skype",
        "com.google.Chrome": "Google Chrome",
        "com.apple.Safari": "Safari",
        "org.mozilla.firefox": "Firefox",
        "company.thebrowser.Browser": "Arc",
        "com.microsoft.edgemac": "Microsoft Edge",
        "com.yandex.desktop.yandex-browser": "Yandex Browser"
    ]

    /// They play a lot besides calls.
    private static let browsers: Set = [
        "com.google.Chrome", "com.apple.Safari", "org.mozilla.firefox", "company.thebrowser.Browser", "com.microsoft.edgemac",
        "com.yandex.desktop.yandex-browser"
    ]

    public static func isBrowser(_ bundleID: String) -> Bool { browsers.contains(bundleID) }

    /// Parts of the system that carry the sound for a program. They live on without it.
    private static let carriers = ["com.apple.avconferenced": "com.apple.FaceTime", "com.apple.webkit.gpu": "com.apple.Safari"]
    private static let known: [String: String] = Dictionary(uniqueKeysWithValues: names.keys.map { ($0.lowercased(), $0) })

    public static let bundleIDs = Set(names.keys)

    public static func isCallApp(bundleID: String?) -> Bool { bundleID.map(bundleIDs.contains) ?? false }

    public static func name(_ bundleID: String) -> String? { names[bundleID] }

    /// The program a process belongs to: browsers and others leave the sound to helpers, `com.google.Chrome.helper`.
    public static func app(ofProcess bundleID: String?) -> String? {
        guard let id = bundleID?.lowercased(), !id.isEmpty else { return nil }
        if let carrier = carriers[id] { return carrier }
        return known.first { id == $0.key || id.hasPrefix($0.key + ".") }?.value
    }
}
