import AppKit
import IthildinKit
import NotchCore
import SwiftUI

/// Who has made the app and where to find it.
enum AboutInfo {
    static let name = "Ithildin"
    static let author = "Alexey Trofimov"
    static let site = URL(string: "https://4yvi.ru")!
    static let source = URL(string: "https://github.com/4yvi/ithildin")!
    static let issues = URL(string: "https://github.com/4yvi/ithildin/issues")!
    static let notices = URL(string: "https://github.com/4yvi/ithildin/blob/main/THIRD_PARTY_NOTICES.md")!
    /// How the speech models were compared, a part of the README.
    static let comparison = URL(string: "https://github.com/4yvi/ithildin#which-speech-model-to-choose")!
    static let comparisonInRussian = URL(string: "https://github.com/4yvi/ithildin/blob/main/README.ru.md#какую-модель-выбрать")!
}

/// It has the frame and the buttons of the system, is not transparent and keeps its size, so it is no `GlassWindow`.
final class AboutWindow: NSWindow, DockWindow {
    var dock: DockPresence?

    init() {
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = NSColor(AboutView.background)
        isReleasedWhenClosed = false
        isRestorable = false
        tabbingMode = .disallowed
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    }

    override func close() {
        super.close()
        dock?.closed(self)
    }

    override func becomeKey() {
        super.becomeKey()
        dock?.used(self)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close() } else { super.keyDown(with: event) }
    }
}

/// One window, made when it is asked for: a closed one keeps no memory and no clock.
@MainActor
final class AboutWindowController: NSObject, NSWindowDelegate {
    private(set) var window: AboutWindow?
    private var lang = Lang.en
    private let dock: DockPresence?

    init(dock: DockPresence? = nil) { self.dock = dock }

    func show(_ lang: Lang) {
        languageChanged(lang)
        let window = window ?? makeWindow(lang)
        window.comeForward()
    }

    func languageChanged(_ lang: Lang) {
        guard let window, lang != self.lang else { return }
        fill(window, lang)
    }

    /// Not on the screen yet.
    func makeWindow(_ lang: Lang) -> AboutWindow {
        let window = AboutWindow()
        self.window = window
        window.delegate = self
        window.dock = dock
        fill(window, lang)
        window.center()
        return window
    }

    private func fill(_ window: AboutWindow, _ lang: Lang) {
        self.lang = lang
        let content = NSHostingView(rootView: AboutView(lang: lang) { [weak window] in
            // Not while the view still handles the key: closing takes it down.
            DispatchQueue.main.async { window?.close() }
        })
        // The scene goes under the transparent title bar.
        content.safeAreaRegions = []
        window.title = Phrase.about(lang)
        // The texts of the other language may need another height. The upper edge stays.
        let size = content.fittingSize, top = window.frame.maxY
        window.contentView = content
        window.setContentSize(size)
        window.setFrameOrigin(CGPoint(x: window.frame.minX, y: top - window.frame.height))
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window = nil
    }
}

private struct AboutView: View {
    static let background = Color(red: 0x1d / 255, green: 0x1f / 255, blue: 0x23 / 255)
    private static let text = Color(red: 0xf2 / 255, green: 0xf3 / 255, blue: 0xf4 / 255)
    private static let dim = Color(red: 0xa9 / 255, green: 0xae / 255, blue: 0xb5 / 255)
    private static let width: CGFloat = 460

    let lang: Lang
    let close: () -> Void

    /// There is no version without an app bundle, as in `swift run`.
    private var version: String {
        let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return number.map { "\(Phrase.version(lang)) \($0)" } ?? Phrase.developmentBuild(lang)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Mascot()
                // Whole points, so that the bottom edge stays sharp.
                .frame(width: Self.width,
                       height: (Self.width * CGFloat(MascotFrame.height) / CGFloat(MascotFrame.width)).rounded())
            details.padding(EdgeInsets(top: 20, leading: 24, bottom: 22, trailing: 24))
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .font(.system(size: 14))
        .foregroundStyle(Self.text)
        .background(Self.background)
        // The window does this itself, but not while a link has the keyboard focus.
        .onExitCommand(perform: close)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 60, height: 60)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(AboutInfo.name).font(.system(size: 24, weight: .bold)).frame(minHeight: 28)
                        .accessibilityAddTraits(.isHeader)
                    Text(version).foregroundStyle(Self.dim).textSelection(.enabled).frame(minHeight: 20)
                }
            }
            Text(Phrase.aboutSummary(lang)).lineSpacing(3).frame(minHeight: 20)
            VStack(alignment: .leading, spacing: 12) {
                Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
                HStack(spacing: 0) {
                    Text("\(Phrase.madeBy(lang)) \(Text(AboutInfo.author).fontWeight(.semibold)), ")
                    Link(AboutInfo.site.host() ?? AboutInfo.site.absoluteString, destination: AboutInfo.site)
                        .buttonStyle(AboutLinkStyle())
                }
                .frame(minHeight: 20)
            }
            .padding(.bottom, 12)
            HStack(spacing: 8) {
                Link(Phrase.sourceCode(lang), destination: AboutInfo.source)
                Link(Phrase.reportBug(lang), destination: AboutInfo.issues)
            }
            .buttonStyle(AboutButtonStyle())
            // Side by side where the language is short enough for it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) { license(trailing: " ") }
                VStack(alignment: .leading, spacing: 0) { license(trailing: "") }
            }
            .font(.system(size: 13))
        }
    }

    @ViewBuilder
    private func license(trailing: String) -> some View {
        Text(Phrase.freeAndOpen(lang) + trailing).foregroundStyle(Self.dim).frame(minHeight: 19)
        Link(Phrase.thirdParty(lang), destination: AboutInfo.notices).buttonStyle(AboutLinkStyle()).frame(minHeight: 19)
    }
}

/// Green text, underlined under the pointer.
private struct AboutLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }

    private struct Label: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .underline(isHovered)
                .foregroundStyle(Color(red: 0x7d / 255, green: 1, blue: 0xb8 / 255))
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(.rect)
                .onHover { isHovered = $0 }
                .pointerStyle(.link)
        }
    }
}

private struct AboutButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }

    private struct Label: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .fontWeight(.medium)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background(.white.opacity(isHovered ? 0.14 : 0.08), in: .capsule)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(.capsule)
                .onHover { isHovered = $0 }
        }
    }
}
