import IthildinKit
import NotchCore
import SwiftUI

/// The colour of a light: that of the state, one of the usual ones, or any other by its number.
struct ColorRow: View {
    /// What it belongs to, for VoiceOver.
    var name: String
    /// Nil: as it is meant to be.
    var color: RGBA?
    var usual: [RGBA]
    var lang: Lang
    /// Another number: what is being typed is no longer wanted.
    var restores: Int
    /// False when it stands under a title already.
    var hasTitle = true
    /// `tries`: whether the notch shows it.
    var set: (_ color: RGBA?, _ tries: Bool) -> Void

    /// What is being typed. Nil: the field shows the colour.
    @State private var draft: String?
    @State private var isWrong = false

    private var isOwn: Bool { color.map { color in !LightColor.allCases.contains { $0.rgba == color } } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Flow {
                if hasTitle { Line(Phrase.effectColor(lang)).foregroundStyle(Look.dim).frame(height: ColorSample.height).accessibilityHidden(true) }
                asDesigned
                HStack(spacing: 0) { ForEach(LightColor.allCases, id: \.self, content: sample) }
                HStack(spacing: 6) {
                    PixelSquare(colors: color.map { [$0] } ?? usual).frame(width: 14, height: 14)
                    Field(
                        name: Phrase.colorByHex(lang), text: draft ?? color?.hexString.uppercased() ?? "", prompt: "HEX", width: 86, isSelected: isOwn,
                        onEnd: { take(tries: true) }, onCancel: forget, set: { (draft, isWrong) = ($0, false) }
                    )
                    .frame(width: 86)
                }
                if isWrong {
                    Line(Phrase.wrongHex(lang)).fixedSize().foregroundStyle(Look.warning).frame(height: ColorSample.height).padding(.leading, 4)
                }
            }
            if let color, isDark(color) {
                Line(Phrase.darkColor(lang)).foregroundStyle(Look.warning).padding(.top, 6)
            }
        }
        .padding(.bottom, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Phrase.effectColor(lang) + ": " + name)
        .onChange(of: color) { forget() }
        .onChange(of: restores) { forget() }
        // Another subject may be chosen while the owner is still in the field.
        .onDisappear { take(tries: false) }
    }

    private var asDesigned: some View {
        let title = Phrase.asDesigned(lang), isOn = color == nil
        return Press(name: Phrase.effectColor(lang) + ": " + title, isSelected: isOn) { choose(nil) } label: {
            HStack(spacing: 7) {
                PixelSquare(colors: usual).frame(width: 14, height: 14)
                Line(title).fixedSize()
            }
            .padding(.horizontal, 9).frame(height: ColorSample.height)
            .modifier(Bordered(border: isOn ? Look.text : Look.line))
        }
    }

    private func sample(_ one: LightColor) -> some View {
        let isOn = one.rgba == color
        return Press(name: one.title(lang), isSelected: isOn, radius: ColorSample.radius) { choose(one.rgba) } label: {
            ColorSample(color: one.rgba, isOn: isOn)
        }
        .help(one.title(lang))
    }

    private func isDark(_ color: RGBA) -> Bool { color.contrastWithBlack < LightColor.leastContrast }

    private func forget() { (draft, isWrong) = (nil, false) }

    private func choose(_ color: RGBA?) {
        forget()
        set(color, true)
    }

    /// What was typed. An empty field goes back to the colour there is.
    private func take(tries: Bool) {
        let text = (draft ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return draft = nil }
        guard let color = RGBA(hexString: text) else {
            if tries && !isWrong { announce(.wrongHex) }
            return isWrong = true
        }
        draft = nil
        set(color, tries)
        if tries && isDark(color) { announce(.darkColor) }
    }

    private func announce(_ phrase: Phrase) { AccessibilityNotification.Announcement(phrase(lang)).post() }
}

private struct ColorSample: View {
    static let width = 23.0, height = 30.0, radius = 7.0
    var color: RGBA
    var isOn: Bool

    var body: some View {
        PixelSquare(colors: [color]).frame(width: 18, height: 18)
            .frame(width: Self.width, height: Self.width)
            .modifier(Lit(radius: Self.radius))
            .overlay { if isOn { RoundedRectangle(cornerRadius: Self.radius, style: .circular).strokeBorder(Look.text, lineWidth: 1) } }
            .frame(height: Self.height)
    }
}

/// A square with stairs for corners. Several colours stand side by side in it.
private struct PixelSquare: View {
    var colors: [RGBA]

    private struct Stairs: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                // Not one over another: seams of half a point would show.
                path.addRect(rect.insetBy(dx: 2, dy: 0))
                path.addRect(CGRect(x: rect.minX, y: rect.minY + 2, width: 2, height: rect.height - 4))
                path.addRect(CGRect(x: rect.maxX - 2, y: rect.minY + 2, width: 2, height: rect.height - 4))
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) { ForEach(colors.indices, id: \.self) { Color(colors[$0]) } }.clipShape(Stairs()).accessibilityHidden(true)
    }
}
