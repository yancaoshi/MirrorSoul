import SwiftUI

/// Voice capture (PRD B9, UI_SPEC §4.4b): tap Jot → talk → Stop → auto-classified records.
/// With a `category` (from a category view) everything goes into that category.
struct CaptureSheet: View {
    var category: RecordCategory?
    /// Put on every record: the shelf this was opened from.
    var addedTags: [String] = []
    var title: String? = nil
    /// Words typed in a category view: read and checked here, without listening.
    var typedText: String? = nil
    /// From Talk: always checked first, and the conversation gets a line that leads to the records.
    var fromTalk = false
    var onSaved: () -> Void = {}

    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var speech = SpeechRecognizer()
    @State private var phase: Phase = .starting
    @State private var typed = ""
    @State private var saved: [RecordEntry] = []
    @State private var review: [RecordEntry] = []
    @State private var sending = false
    @State private var detent: PresentationDetent = .medium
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
            .navigationTitle(title.map { Text(verbatim: $0) } ?? category.map { Text($0.title) } ?? Text("Jot"))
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
        .presentationDetents([.medium, .large], selection: $detent)
        .interactiveDismissDisabled(phase == .saving || phase == .review)
        .task {
            if let typedText { await save(typedText) } else { await begin() }
        }
        .onDisappear { speech.cancel() }
    }

    // MARK: Phases

    private var isPaused: Bool { speech.state == .paused }

    private var listening: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Text(isPaused ? "Paused" : "Speak")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isPaused ? AnyShapeStyle(.secondary) : AnyShapeStyle(Spectrum.color(at: settings.hue)))
                    .contentTransition(.opacity)
                Waveform(level: speech.level, color: Spectrum.color(at: settings.hue))
                    .frame(height: 22)
                    .opacity(isPaused ? 0.35 : 1)
            }
            .animation(.smooth, value: isPaused)
            // Long speech scrolls; the newest words stay in view.
            ScrollView {
                Text(speech.transcript.isEmpty ? String(localized: "Say anything.") : speech.transcript)
                    .font(.system(.title3, design: .serif))
                    .lineSpacing(6)
                    .foregroundStyle(speech.transcript.isEmpty ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            }
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .frame(maxHeight: .infinity)
            controls {
                control("Type", symbol: "keyboard") {
                    Task {
                        typed = await speech.finish()
                        phase = .typing
                    }
                }
                control(isPaused ? "Resume" : "Pause", symbol: isPaused ? "mic" : "pause") {
                    if isPaused { speech.resume() } else { Task { await speech.pause() } }
                }
            } send: {
                Task { await finishListening() }
            }
            .disabled(sending)
        }
        .onChange(of: speech.state) { _, state in
            if state == .failed || state == .unavailable {
                // Never lose what was said: it goes on as text.
                typed = speech.transcript
                phase = typed.isEmpty ? .failed : .typing
            }
        }
        .onChange(of: speech.transcript.count > 90, initial: true) { _, long in
            if long { detent = .large }
        }
    }

    private var typing: some View {
        VStack(spacing: 14) {
            TextField("What happened?", text: $typed, axis: .vertical)
                .font(.system(.title3, design: .serif))
                .lineSpacing(6)
                .frame(maxHeight: .infinity, alignment: .top)
            controls {
                if speech.state != .denied {
                    control("Speak", symbol: "mic") { Task { await begin(after: typed) } }
                }
            } send: {
                Task { await save(typed) }
            }
        }
        .onChange(of: typed.count > 90, initial: true) { _, long in
            if long { detent = .large }
        }
    }

    /// Everything the thumb needs in one row: other ways on the left, Send on the right.
    private func controls(@ViewBuilder others: () -> some View, send: @escaping () -> Void) -> some View {
        let empty = (phase == .typing ? typed : speech.transcript).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(alignment: .top, spacing: 22) {
            others()
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                Button(action: send) {
                    Group {
                        if sending { ProgressView() } else { Image(systemName: "arrow.up").font(.title2.weight(.semibold)) }
                    }
                    .frame(width: 56, height: 56)
                }
                .buttonStyle(.prominentCircle)
                .disabled(empty)
                .opacity(empty ? 0.4 : 1)
                .accessibilityLabel(Text("Send"))
                .accessibilityIdentifier("capture.send")
                Text("Send").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
    }

    private func control(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 4) {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.title3)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 56, height: 56)
                    .background(Warmth.soft, in: Circle())
            }
            .buttonStyle(.pressableCard)
            .accessibilityLabel(Text(title))
            Text(title).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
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
                            let facts = [entry.facts, entry.tags.joined(separator: " · "),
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
            if category == nil, addedTags.isEmpty, model.consentedLLMConfig == nil {
                Label(model.canTalk ? "Kept in Journal, since sorting needs your OK to use the model."
                                      : "Kept in Journal. Connect a model and it will sort what you say into Ledger, To-do and more.",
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

    private func begin(after text: String = "") async {
        phase = .starting
        guard await speech.requestPermissions() else {
            phase = text.isEmpty ? .failed : .typing
            return
        }
        speech.start(after: text)
        phase = speech.state == .listening ? .listening : (text.isEmpty ? .failed : .typing)
    }

    private func finishListening() async {
        sending = true
        defer { sending = false }
        let text = await speech.finish()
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
        // Nothing to sort with: what is written in a shelf is a note there.
        let unsorted = model.consentedLLMConfig == nil && !addedTags.isEmpty
        var drafts = await model.captureService.read(text, category: category ?? (unsorted ? .notes : nil))
        for index in drafts.indices where drafts[index].change == nil { drafts[index].tags = Tags.clean(addedTags + drafts[index].tags) }
        if fromTalk || CaptureService.needsReview(drafts) {
            review = drafts.map { $0.preview() }
            phase = .review
            return
        }
        keep(drafts)
        // A typed note needs no "saved" page: the list behind shows it.
        if typedText != nil, phase == .saved { dismiss() }
    }

    private func keepReviewed() {
        keep(review.map { RecordDraft(category: $0.category, body: $0.body, data: $0.data, occurredAt: $0.occurredAt, tags: $0.tags,
                                      change: $0.change, changedID: $0.change == nil ? nil : $0.id) })
        if phase == .saved { dismiss() }
    }

    private func keep(_ drafts: [RecordDraft]) {
        do {
            saved = fromTalk ? try model.keepFromTalk(drafts) : try model.captureService.keep(drafts, source: source)
            model.didChangeData()
            onSaved()
            phase = drafts.isEmpty ? .failed : .saved
        } catch {
            phase = .failed
        }
    }
}

/// A quiet line of dots that rises with the voice, in the theme colour.
struct Waveform: View {
    var level: Float
    var color: Color
    @State private var levels = [Float](repeating: 0, count: 24)

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule().fill(index < 8 ? color : index < 16 ? Warmth.companion : Warmth.spark).frame(width: 3, height: 3 + 19 * CGFloat(min(1, levels[index])))
            }
        }
        .onChange(of: level) { _, now in levels = levels.dropFirst() + [now] }
        .animation(.easeOut(duration: 0.1), value: levels)
        .accessibilityHidden(true)
    }
}
