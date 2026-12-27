import SwiftUI

/// Voice capture (PRD B9, UI_SPEC §4.4b): tap Jot → talk → Stop → auto-classified records.
/// With a `category` (from a category view) everything goes into that category.
struct CaptureSheet: View {
    var category: RecordCategory?
    /// Words typed in a category view: read and checked here, without listening.
    var typedText: String? = nil
    var onSaved: () -> Void = {}

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var speech = SpeechRecognizer()
    @State private var phase: Phase = .starting
    @State private var typed = ""
    @State private var saved: [RecordEntry] = []
    @State private var review: [RecordEntry] = []
    @State private var pendingText = ""
    @State private var askingConsent = false

    enum Phase: Equatable {
        case starting
        case listening
        case typing
        case saving
        case review
        case saved
        case failed
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Group {
                switch phase {
                case .starting:
                    ProgressView()
                        .frame(maxHeight: .infinity)
                case .listening:
                    listening
                case .typing:
                    typing
                case .saving:
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Saving…").foregroundStyle(.secondary)
                    }
                    .frame(maxHeight: .infinity)
                case .review:
                    ReviewList(records: $review) { keepReviewed() }
                case .saved:
                    savedList
                case .failed:
                    failed
                }
                }
                .id(phase)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
            .animation(.smooth(duration: 0.28), value: phase)
            .padding(20)
            .background(Warmth.background.ignoresSafeArea())
            .navigationTitle(category.map { Text($0.title) } ?? Text("Jot"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if phase != .saved {
                        Button("Cancel") {
                            speech.cancel()
                            dismiss()
                        }
                    }
                }
            }
        }
        .aiConsentAlert(isPresented: $askingConsent, declineLabel: "Skip") {
            model.grantAIConsent()
            Task { await store(pendingText) }
        } onDecline: {
            Task { await store(pendingText) }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(phase == .saving || phase == .review)
        .task {
            if let typedText { await save(typedText) } else { await begin() }
        }
        .onDisappear { speech.cancel() }
    }

    // MARK: Phases

    private var listening: some View {
        VStack(spacing: 20) {
            Text("Listening…")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
            LevelMeter(level: speech.level)
                .frame(height: 48)
                .padding(.top, 4)
            ScrollView {
                Text(speech.transcript.isEmpty ? String(localized: "Say anything.") : speech.transcript)
                    .font(.system(.title3, design: .serif))
                    .lineSpacing(6)
                    .foregroundStyle(speech.transcript.isEmpty ? Color.secondary : Color.primary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            Button {
                Task { await finishListening() }
            } label: {
                Image(systemName: "stop.fill")
                    .font(.title2)
                    .frame(width: 64, height: 64)
            }
            .buttonStyle(.prominentCircle)
            .accessibilityLabel(Text("Stop and save"))
            .sensoryFeedback(.impact(weight: .light), trigger: phase)
            Button("Type") {
                typed = speech.stop()
                phase = .typing
            }
            .font(.footnote)
        }
        .onChange(of: speech.state) { _, state in
            if state == .failed && speech.transcript.isEmpty { phase = .failed }
        }
    }

    private var typing: some View {
        VStack(spacing: 16) {
            TextField("What happened?", text: $typed, axis: .vertical)
                .lineLimit(3...8)
                .textFieldStyle(.roundedBorder)
            Button {
                Task { await save(typed) }
            } label: {
                Text("Save").frame(maxWidth: .infinity)
            }
            .buttonStyle(.prominent)
            .controlSize(.large)
            .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Spacer()
        }
    }

    private var savedList: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(.green)
                .symbolEffect(.bounce, value: phase)
            Text("Kept safe.")
                .font(.system(.title3, design: .serif))
            VStack(alignment: .leading, spacing: 10) {
                ForEach(saved) { entry in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: entry.category.symbol)
                            .foregroundStyle(.secondary)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.category.title).font(.caption).foregroundStyle(.secondary)
                            Text(entry.body).lineLimit(3)
                            // What was understood, so a wrong amount or day is seen before Done.
                            let facts = [entry.facts,
                                         Calendar.current.isDateInToday(entry.occurredAt) ? "" : entry.occurredAt.formatted(.dateTime.month().day().weekday())]
                                .filter { !$0.isEmpty }
                            if !facts.isEmpty {
                                Text(verbatim: facts.joined(separator: " · ")).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .warmCard(padding: 14)
            // Without a model nothing can be sorted: say why it all landed in the journal.
            if category == nil, model.consentedLLMConfig == nil {
                Label(model.canTalk ? "Kept in Journal, since sorting needs your OK to use the model."
                                      : "Kept in Journal. Connect a model and it will sort what you say into Ledger, Mood and more.",
                      systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer()
            HStack(spacing: 12) {
                Button {
                    try? model.database.deleteEntries(ids: saved.map(\.id))
                    model.didChangeData()
                    dismiss()
                } label: {
                    Text("Undo").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    dismiss()
                } label: {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.prominent)
            }
            .controlSize(.large)
        }
    }

    private var failed: some View {
        VStack(spacing: 16) {
            Image(systemName: speech.state == .denied ? "mic.slash" : "exclamationmark.bubble")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            (speech.state == .denied
                 ? Text("Microphone or speech recognition is off for MirrorSoul. You can type instead, or turn them on in Settings.")
                 : Text("Didn't catch that. Retry or type instead."))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 12) {
                Button {
                    phase = .typing
                } label: {
                    Text("Type").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                if speech.state != .denied {
                    Button {
                        Task { await begin() }
                    } label: {
                        Text("Retry").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.prominent)
                }
            }
            .controlSize(.large)
        }
    }

    // MARK: Actions

    private func begin() async {
        phase = .starting
        guard await speech.requestPermissions() else {
            phase = .failed
            return
        }
        speech.start()
        phase = speech.state == .listening ? .listening : .failed
    }

    private func finishListening() async {
        let text = speech.stop()
        guard !text.isEmpty else {
            phase = .failed
            return
        }
        await save(text)
    }

    /// Asks once per provider before the text goes to the model for sorting.
    /// Skipping keeps it on the device, saved to the journal unchanged.
    private func save(_ text: String) async {
        if model.canTalk, !model.hasAIConsent {
            phase = .saving
            pendingText = text
            askingConsent = true
            return
        }
        await store(text)
    }

    private var source: EntrySource { category == nil ? .voice : .categoryInput }

    private func store(_ text: String) async {
        phase = .saving
        let drafts = await model.captureService.read(text, category: category)
        if CaptureService.needsReview(drafts) {
            review = drafts.map { $0.preview() }
            phase = .review
            return
        }
        keep(drafts)
        // A typed note needs no "saved" page: the list behind shows it.
        if typedText != nil, phase == .saved { dismiss() }
    }

    private func keepReviewed() {
        keep(review.map { RecordDraft(category: $0.category, body: $0.body, data: $0.data, occurredAt: $0.occurredAt) })
        if phase == .saved { dismiss() }
    }

    private func keep(_ drafts: [RecordDraft]) {
        do {
            saved = try model.captureService.keep(drafts, source: source)
            model.didChangeData()
            onSaved()
            phase = saved.isEmpty ? .failed : .saved
        } catch {
            phase = .failed
        }
    }
}

/// Simple voice level bars.
private struct LevelMeter: View {
    var level: Float

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            ForEach(0..<13, id: \.self) { index in
                let shape = 1 - abs(Double(index) - 6) / 7
                Capsule()
                    .fill(.tint)
                    .frame(width: 6, height: max(6, 48 * CGFloat(Double(level) * shape)))
            }
        }
        .animation(.easeOut(duration: 0.12), value: level)
        .accessibilityHidden(true)
    }
}
