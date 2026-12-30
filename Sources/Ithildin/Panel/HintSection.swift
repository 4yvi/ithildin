import HintCore
import IthildinKit
import NotchCore
import PixelCore
import SwiftUI

/// What the owner does with the hints in the panel.
enum HintAction: Equatable {
    case toggle
    case mode(HintMode)
    /// In a meeting it begins the question or ends it, otherwise it turns the microphone on or off.
    case microphone
    case ask(String)
    /// In a work call: whether what he says is followed too.
    case hearOwner(Bool)
    case allowSound
}

/// A question that is being typed. It stays when the panel closes, until it is sent.
@MainActor @Observable
final class HintDraft {
    var text = "" { didSet { tell() } }
    var isFocused = false { didSet { tell() } }
    /// Whether the panel has to stay as it is.
    @ObservationIgnored var onTyping: (Bool) -> Void = { _ in }
    /// A shortcut has asked for the cursor, and the field may not be there yet.
    var isWanted = false
    @ObservationIgnored private var wasTyping = false

    var isTyping: Bool { isFocused && !question.isEmpty }
    var question: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The panel has closed, and the notch knows what that means.
    func panelClosed() { (wasTyping, isFocused, isWanted) = (false, false, false) }

    private func tell() {
        if isTyping == wasTyping { return }
        wasTyping = isTyping
        onTyping(isTyping)
    }
}

/// The hints in the open notch: their switch, and while they are on, what kind of talk it is, the microphone and the field.
struct HintSection: View {
    var hints: PanelState.Hints
    var lang: Lang
    @Environment(PanelActions.self) private var actions
    @Environment(PanelVoice.self) private var voice

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                PixelView(content: .art(.hint, mode: "still"), size: 18, color: hints.isOn ? hints.color : RGBA(hex: 0x6b6b76), isStill: true).accessibilityHidden(true)
                HStack(spacing: 3.5) {
                    Line(Phrase.hints(lang)).fixedSize()
                    Line(hints.problem ?? hints.status).foregroundStyle(hints.problem == nil ? Ink.dim : Ink.red)
                }
                Spacer(minLength: 0)
                if let title = hints.remedy {
                    Button(title) { if hints.leadsToSettings { actions.openSettings() } else { actions.hint(.allowSound) } }
                        .buttonStyle(PanelButtonStyle(isSmall: true))
                        .tip(of: hints.leadsToSettings ? .settings : nil)
                }
                HintSwitch(name: Phrase.hints(lang), isOn: hints.isOn, color: Color(hints.color)) { actions.hint(.toggle) }
                    .tip(of: .hints, (hints.isOn ? Phrase.turnHintsOff : .turnHintsOn)(lang))
            }
            .frame(minHeight: 32)
            if hints.isOn {
                HStack(spacing: 10) {
                    modes
                    Spacer(minLength: 0)
                    if let title = hints.ownerTitle {
                        Button(title) { actions.hint(.hearOwner(hints.isOwnerMuted)) }.buttonStyle(PanelButtonStyle(isSmall: true))
                    }
                    microphone
                }
                .padding(.top, 8)
                HintField(hints: hints, lang: lang).padding(.top, 8)
            }
        }
    }

    private var modes: some View {
        HStack(spacing: 2) {
            ForEach([(HintMode.interview, Phrase.interview), (.work, .workMeeting)], id: \.0) { mode, title in
                let isOn = mode == hints.mode
                Button { actions.hint(.mode(mode)) } label: {
                    Line(title(lang)).fixedSize()
                        .foregroundStyle(isOn ? .white : Ink.text)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(isOn ? Color(hex: 0x34343c) : .clear, in: .rect(cornerRadius: 8))
                        .contentShape(.rect)
                }
                .buttonStyle(HoverButtonStyle(radius: 8))
                // The shortcut goes to the other one.
                .tip(of: isOn ? nil : .mode, title(lang))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color(hex: 0x17171b), in: .rect(cornerRadius: 9))
    }

    private var microphone: some View {
        Button { actions.hint(.microphone) } label: { MicrophoneIcon(hints: hints, frame: voice.frame) }
            .buttonStyle(HoverButtonStyle(radius: 8))
            .tip(of: .microphone, hints.microphone, isIcon: true)
            .accessibilityLabel(hints.microphone)
            .accessibilityAddTraits(hints.isListening ? .isSelected : [])
    }
}

/// It fills with the voice of the owner. The place to press is wider than the icon.
private struct MicrophoneIcon: View {
    var hints: PanelState.Hints
    /// Nil with reduced motion.
    var frame: Int?
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PixelView(content: content, size: 18, color: hints.color, isStill: true)
            .shadow(color: Color(hints.color).opacity(hints.isListening ? 0.6 : 0), radius: 4)
            .scaleEffect(isHovering && !reduceMotion ? 1.1 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isHovering)
            .frame(width: 38, height: 34)
            .contentShape(.rect)
            .onHover { isHovering = $0 }
    }

    private var content: PixelView.Content {
        if hints.isListening, let frame { return .voice(frame, .hmic) }
        return .art(.hmic, mode: hints.isListening ? "rec" : "still")
    }
}

private struct HintSwitch: View {
    var name: String
    var isOn: Bool
    var color: Color
    var press: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: press) {
            Capsule().fill(isOn ? color : Color(hex: 0x3a3a42))
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.4), radius: 1, y: 1).frame(width: 18, height: 18).padding(2)
                }
                .frame(width: 38, height: 22)
                .contentShape(.rect)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isOn)
        }
        .buttonStyle(HoverButtonStyle(radius: 11))
        .accessibilityLabel(name)
        .accessibilityValue(isOn ? "1" : "0")
        .accessibilityAddTraits(.isToggle)
    }
}

/// While the owner speaks, his words come into it.
private struct HintField: View {
    var hints: PanelState.Hints
    var lang: Lang
    @Environment(PanelActions.self) private var actions
    @Environment(HintDraft.self) private var draft
    @FocusState private var isFocused: Bool
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        field
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 36)
            .background(Color(hex: 0x101013), in: shape)
            .overlay { shape.strokeBorder(Color(hex: isHovering ? 0x55555f : 0x2e2e35), lineWidth: 1).allowsHitTesting(false) }
            .contentShape(.rect)
            .simultaneousGesture(TapGesture().onEnded(take))
            .onChange(of: isFocused) { draft.isFocused = isFocused }
            .onDisappear { draft.isFocused = false }
            .onHover { isHovering = $0 }
            // Whoever is typing is there already.
            .tip(of: isFocused || hints.isHearing ? nil : .ask)
            .onChange(of: draft.isWanted, initial: true) {
                if !draft.isWanted { return }
                // Once the panel is laid out and its window has the keyboard.
                DispatchQueue.main.async {
                    draft.isWanted = false
                    take()
                }
            }
    }

    @ViewBuilder private var field: some View {
        @Bindable var draft = draft
        if hints.isHearing {
            // The end of a long question matters more.
            Text(hints.heard).font(.system(size: 14)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.head)
                .accessibilityLabel(Phrase.question(lang)).accessibilityValue(hints.heard)
        } else {
            TextField(Phrase.question(lang), text: $draft.text, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .font(.system(size: 14)).foregroundStyle(Ink.text)
                .focused($isFocused)
                .onSubmit(send)
                .background(alignment: .leading) {
                    if draft.text.isEmpty { Line(Phrase.typeQuestion(lang), size: 14, lineHeight: 20).foregroundStyle(Color(hex: 0x8f8f9a)).accessibilityHidden(true) }
                }
                .accessibilityLabel(Phrase.question(lang))
        }
    }

    /// The panel stays open from now on, and only then its window takes the keyboard.
    private func take() {
        if hints.isHearing { return }
        actions.beginTyping()
        DispatchQueue.main.async { isFocused = true }
    }

    private func send() {
        let question = draft.question
        if question.isEmpty { return }
        draft.text = ""
        actions.hint(.ask(question))
        DispatchQueue.main.async { isFocused = true }
    }
}
