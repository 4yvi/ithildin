import AppKit
import IthildinKit
import NotchCore
import SwiftUI

/// What every window has around its panels.
struct GlassFrame<Content: View>: View {
    var title: String
    /// After the title.
    var detail = ""
    var lang: Lang
    var window: WindowActions
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(title: title, detail: detail, lang: lang, window: window)
            content().padding(.horizontal, 10).padding(.bottom, 10)
        }
        .padding(1)
        .overlay { RoundedRectangle(cornerRadius: Look.windowRadius, style: .circular).strokeBorder(Look.edge, lineWidth: 1).allowsHitTesting(false) }
        .foregroundStyle(Look.text)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, Locale(identifier: lang == .en ? "en_US" : "ru_RU"))
    }
}

/// The whole window: black panels on smoked glass.
struct SettingsView: View {
    var model: SettingsModel
    /// The buttons of the window. Nothing for a picture.
    var window = WindowActions()

    var body: some View {
        GlassFrame(title: Phrase.settings(model.lang), lang: model.lang, window: window) {
            HStack(spacing: 10) {
                SideBar(model: model)
                PageView(model: model)
            }
        }
    }
}

struct WindowActions {
    var close: () -> Void = {}
    var minimize: () -> Void = {}
    var zoom: () -> Void = {}
}

private struct HeaderBar: View {
    var title: String
    var detail: String
    var lang: Lang
    var window: WindowActions
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                light(0xff5f57, "xmark", .closeWindow, window.close)
                light(0xfebc2e, "minus", .minimize, window.minimize)
                light(0x28c840, "plus", .zoomWindow, window.zoom)
            }
            .onHover { isHovering = $0 }
            Line(title, weight: .semibold).padding(.leading, 8).allowsHitTesting(false).accessibilityAddTraits(.isHeader)
            if !detail.isEmpty { Line(detail).fixedSize().foregroundStyle(Look.dim).padding(.leading, 4).allowsHitTesting(false) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
        .background { DragArea() }
    }

    private func light(_ color: UInt32, _ sign: String, _ name: Phrase, _ action: @escaping () -> Void) -> some View {
        Press(name: name(lang), radius: 6, action: action) {
            LightDisc(color: Color(hex: color)).overlay {
                if isHovering { Image(systemName: sign).font(.system(size: 7, weight: .heavy)).foregroundStyle(.black.opacity(0.55)) }
            }
        }
    }
}

/// Darker while it is pressed, like the buttons of the system.
private struct LightDisc: View {
    var color: Color
    @Environment(\.touch) private var touch

    var body: some View {
        Circle().fill(color).overlay { if touch == .down { Circle().fill(.black.opacity(0.28)) } }.frame(width: 12, height: 12)
    }
}

/// The window is moved by its header, and two clicks there make it large.
struct DragArea: NSViewRepresentable {
    final class View: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount > 0 && event.clickCount.isMultiple(of: 2) {
                (window as? GlassWindow)?.headerDoubleClicked()
            } else {
                window?.performDrag(with: event)
            }
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    func makeNSView(context: Context) -> View { View() }
    func updateNSView(_ view: View, context: Context) {}
}

private struct SideBar: View {
    var model: SettingsModel

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Look.sideRadius, style: .circular)
        VStack(spacing: 2) {
            ForEach(model.sections, id: \.self) { section in
                SideButton(section: section, title: section.title(model.lang), isOn: section == model.section) { model.open(section) }
                if section == .notch || section == .country { Color.clear.frame(minHeight: 0, maxHeight: 10) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11).padding(.vertical, 13)
        .frame(width: Look.sideWidth)
        .background(Look.side, in: shape)
        .overlay { shape.strokeBorder(Look.line, lineWidth: 1) }
        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
            let all = model.sections, index = all.firstIndex(of: model.section) ?? 0
            let next = index + (press.key == .upArrow ? -1 : 1)
            if all.indices.contains(next) { model.open(all[next]) }
            return .handled
        }
        .accessibilityElement(children: .contain)
    }
}

private struct SideButton: View {
    var section: SettingsSection
    var title: String
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Press(name: title, isSelected: isOn, radius: 10, action: action) {
            HStack(spacing: 10) {
                SettingsIconView(icon: section.icon, isBright: isOn)
                Line(title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .modifier(Lit(radius: 10))
            .background(isOn ? Look.fill : .clear, in: .rect(cornerRadius: 10, style: .circular))
        }
    }
}

private struct PageView: View {
    var model: SettingsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { SettingsPage(model: model) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 18, leading: 20, bottom: 24, trailing: 20))
        }
        // Every page begins at its top.
        .id(model.section)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Look.panel)
        .clipShape(.rect(cornerRadius: Look.panelRadius, style: .circular))
    }
}

struct SettingsPage: View {
    var model: SettingsModel

    var body: some View {
        switch model.section {
        case .general: GeneralPage(model: model)
        case .notch: NotchPage(model: model)
        case .effects: EffectsPage(model: model)
        case .sounds: SoundsPage(model: model)
        case .calendar: CalendarPage(model: model)
        case .recorder: RecorderPage(model: model)
        case .hints: HintsPage(model: model)
        case .sync: SyncPage(model: model)
        case .country: CountryPage(model: model)
        case .claude: ClaudePage(model: model)
        case .shortcuts: ShortcutsPage(model: model)
        }
    }
}
