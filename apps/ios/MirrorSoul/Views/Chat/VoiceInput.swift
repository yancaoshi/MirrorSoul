import SwiftUI

/// Speaking in Talk (PRD B1): hold and let go to send, or tap the microphone and speak with free hands.
@MainActor
@Observable
final class TalkVoice {
    enum Mode { case holding, handsFree }

    let speech = SpeechRecognizer()
    private(set) var mode: Mode?
    /// The finger has slid up: letting go throws the words away.
    var cancelling = false
    /// Whether the finger is still down; it can leave while the phone asks for permission.
    private var pressed = false

    func begin(holding: Bool) async -> Bool {
        guard mode == nil else { return true }
        pressed = holding
        cancelling = false
        guard await speech.requestPermissions() else { return false }
        speech.start()
        guard speech.state == .listening else { return false }
        mode = holding && pressed ? .holding : .handsFree
        return true
    }

    /// The finger is up. True when that ends a hold.
    func release() -> Bool {
        pressed = false
        return mode == .holding
    }

    func finish() async -> String {
        let text = await speech.finish().trimmingCharacters(in: .whitespacesAndNewlines)
        mode = nil
        return text
    }

    /// Stops at once and hands back what was understood so far.
    @discardableResult
    func stop() -> String {
        let text = speech.transcript
        speech.cancel()
        mode = nil
        return text
    }
}

/// One gesture for both ways: a short touch is a tap, a longer one is a hold that ends when the finger leaves.
struct TapOrHold: ViewModifier {
    var onTap: () -> Void
    var onHold: () -> Void
    var onMove: (CGFloat) -> Void
    var onRelease: () -> Void

    @GestureState private var down = false
    @State private var held = false
    @State private var waiting: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($down) { _, down, _ in down = true }
                .onChanged { if held { onMove($0.translation.height) } }
                .onEnded { _ in
                    waiting?.cancel()
                    if !held { onTap() }
                })
            // Also when the system takes the touch away, where `onEnded` never comes.
            .onChange(of: down) { _, down in
                waiting?.cancel()
                if down {
                    held = false
                    waiting = Task {
                        try? await Task.sleep(for: .milliseconds(280))
                        guard !Task.isCancelled else { return }
                        held = true
                        onHold()
                    }
                } else if held {
                    held = false
                    onRelease()
                }
            }
    }
}

/// What is being heard, above the composer.
struct VoiceCard: View {
    var voice: TalkVoice

    var body: some View {
        let words = voice.speech.transcript
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                Text(words.isEmpty ? String(localized: "I'm listening.") : words)
                    .foregroundStyle(words.isEmpty ? .secondary : .primary)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .frame(maxHeight: 130)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Waveform(level: voice.speech.level, color: .accentColor).frame(height: 22)
                Spacer(minLength: 0)
                if voice.mode == .holding {
                    Text(voice.cancelling ? "Let go to cancel" : "Let go to send · slide up to cancel")
                        .font(.footnote)
                        .foregroundStyle(voice.cancelling ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                }
            }
        }
        .padding(14)
        .background(Warmth.mainSoft, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .opacity(voice.cancelling ? 0.5 : 1)
        .animation(.smooth(duration: 0.2), value: voice.cancelling)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("talk.voice")
    }
}
