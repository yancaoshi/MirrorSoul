import SwiftUI
import UIKit

/// The single conversation (PRD §4.1 slot 1, B1–B5, B7a).
struct ChatView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    @State private var messages: [StoredMessage] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var showModelSettings = false
    @State private var ratings: [String: FeedbackRating] = [:]
    @State private var learned: [FeedbackReason] = []
    @State private var userNote: String?
    @State private var understanding: String?
    @State private var askingWhy: FeedbackTarget?
    @State private var checkIn: StoredMessage?
    @State private var thanked = 0
    @State private var failedSelection: StoredMessage?
    @State private var askingConsent = false
    @State private var photo: TalkPhoto?
    /// Photos of messages that haven't been answered yet, for Retry. Gone with the app.
    @State private var waiting: [String: TalkPhoto] = [:]
    @State private var clearing = false
    @State private var voice = TalkVoice()
    @State private var askingPhotoConsent = false
    @State private var photoProblem: LocalizedStringKey?
    /// What the mirror was asked to save, waiting to be checked.
    @State private var request: TalkRequest?
    /// The "Saved to …" line whose records are open.
    @State private var opened: StoredMessage?
    @FocusState private var composerFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                            if index == 0 || !Calendar.current.isDate(messages[index - 1].createdAt, inSameDayAs: message.createdAt) {
                                EventLine(text: message.createdAt.dayHeader)
                            }
                            MessageRow(message: message, rating: ratings[message.id],
                                       onEventTap: { opened = message },
                                       onFailedTap: { failedSelection = message },
                                       onRate: { rate(message, $0) })
                            .id(message.id)
                            .transition(.asymmetric(
                                insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: message.role == .user ? .bottomTrailing : .bottomLeading)),
                                removal: .opacity))
                        }
                        if sending {
                            TypingIndicator().id("typing")
                                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottomLeading)))
                        }
                    }
                    .animation(.spring(response: 0.4, dampingFraction: 0.85), value: messages.map(\.id))
                    .animation(.smooth, value: sending)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .defaultScrollAnchor(.bottom)
                .scrollDismissesKeyboard(.interactively)
                .overlay {
                    if messages.isEmpty && !sending {
                        ChatGreeting()
                    }
                }
                .onChange(of: messages.count) {
                    if let last = messages.last?.id {
                        withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
            .background(PageBackground())
            // How the mirror talks is chosen in Settings → Mirror, not switched mid-conversation.
            .navigationTitle(Text("Talk"))
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let checkIn {
                        CheckInCard { rating in
                            answerCheckIn(checkIn, rating)
                        } onDismiss: {
                            settings.lastCheckInAt = Date()
                            withAnimation(.smooth) { self.checkIn = nil }
                        }
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    composer
                }
                .animation(.smooth(duration: 0.3), value: checkIn?.id)
            }
            .sensoryFeedback(.impact(flexibility: .soft), trigger: messages.last?.id)
            .sensoryFeedback(.success, trigger: thanked)
            #if DEBUG
            .task { if let sample = DeveloperLaunchOptions.samplePhoto { photo = sample } }
            #endif
            .task(id: model.revision) { reload() }
            .sheet(item: $askingWhy) { target in
                FeedbackReasonSheet { reasons in
                    _ = try? model.database.addFeedback(messageID: target.messageID, kind: target.kind, rating: target.rating,
                                                        reasons: reasons, face: settings.face)
                    thanked += 1
                    reload()
                    learnFromFeedback()
                }
                .presentationDetents([.height(320)])
            }
            .sheet(item: $request) { request in
                CaptureSheet(category: request.category, typedText: request.note, fromTalk: true)
            }
            .sheet(isPresented: $clearing) { ClearChatView() }
            .sheet(item: $opened) { SavedFromTalkView(message: $0) }
            .sheet(isPresented: $showModelSettings) {
                NavigationStack {
                    ModelSettingsView(mode: .settings)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showModelSettings = false }
                            }
                        }
                }
            }
            .aiConsentAlert(isPresented: $askingConsent, declineLabel: "Cancel") {
                model.grantAIConsent()
                Task { await send() }
            }
            .alert(Text("Send photos to \(model.providerName)?"), isPresented: $askingPhotoConsent) {
                Button("Allow") {
                    model.grantPhotoConsent()
                    Task { await send() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The photo goes to \(model.providerName) without its location, to get a reply, and again with your next few messages. A small copy stays in this chat until you clear it.")
            }
            .alert(photoProblem.map { Text($0) } ?? Text(verbatim: ""), isPresented: Binding(get: { photoProblem != nil }, set: { if !$0 { photoProblem = nil } })) {
                Button("OK") {}
            }
            .confirmationDialog(Text("Not sent"), isPresented: Binding(
                get: { failedSelection != nil },
                set: { if !$0 { failedSelection = nil } }
            ), presenting: failedSelection) { message in
                Button("Retry") { Task { await retry(message) } }
                Button("Delete", role: .destructive) { delete(message) }
            }
        }
    }

    // MARK: Composer

    @ViewBuilder private var composer: some View {
        if model.canTalk {
            VStack(alignment: .leading, spacing: 8) {
            if let photo, let image = UIImage(data: photo.jpeg) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Button { self.photo = nil } label: {
                            Image(systemName: "xmark.circle.fill").font(.title3).symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .offset(x: 8, y: -8)
                        .accessibilityLabel(Text("Remove"))
                    }
                    .padding(.top, 6)
                    .padding(.leading, 6)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("talk.photo.preview")
            }
            if voice.mode != nil {
                VoiceCard(voice: voice).transition(.move(edge: .bottom).combined(with: .opacity))
            }
            ZStack {
            HStack(alignment: .bottom, spacing: 8) {
                PhotoButton(onClear: messages.isEmpty ? nil : { clearing = true }) { picked in
                    photo = picked
                    if picked == nil { photoProblem = "This photo can't be read." }
                }
                TextField("Type, or hold to talk", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($composerFocused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Warmth.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Warmth.line, lineWidth: 0.5))
                    .overlay {
                        // Empty and at rest: a touch writes, a hold speaks. While writing, the field is the system's own.
                        if draft.isEmpty && !composerFocused {
                            Color.clear
                                .modifier(TapOrHold(onTap: { composerFocused = true }, onHold: { speak(holding: true) },
                                                    onMove: { voice.cancelling = $0 < -60 }, onRelease: released))
                                .accessibilityHidden(true)
                        }
                    }
                if draft.isEmpty {
                    Image(systemName: "mic")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.tint)
                        .frame(width: 40, height: 40)
                        .background(Warmth.mainSoft, in: Circle())
                        .modifier(TapOrHold(onTap: { speak(holding: false) }, onHold: { speak(holding: true) },
                                            onMove: { voice.cancelling = $0 < -60 }, onRelease: released))
                        .accessibilityElement()
                        .accessibilityLabel(Text("Speak"))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { speak(holding: false) }
                        .accessibilityIdentifier("talk.mic")
                }
                if !draft.isEmpty || photo != nil {
                Button {
                    Task { await send() }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.prominentCircle)
                .disabled((draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && photo == nil) || sending)
                .accessibilityLabel(Text("Send"))
                }
            }
            // Still there while speaking, because the finger is holding on to it.
            .opacity(voice.mode == nil ? 1 : voice.mode == .holding ? 0.35 : 0)
            .allowsHitTesting(voice.mode != .handsFree)
            .accessibilityHidden(voice.mode != nil)
            if voice.mode == .handsFree { handsFreeControls }
            }
            }
            .animation(.smooth, value: photo)
            .animation(.smooth(duration: 0.25), value: voice.mode)
            .sensoryFeedback(.impact, trigger: voice.mode)
            .onChange(of: voice.speech.state) { _, state in
                // Never lose what was said: it goes on as text.
                if voice.mode != nil, state == .failed || state == .unavailable { draft = voice.stop() }
            }
            .onDisappear { if voice.mode != nil { draft = voice.stop() } }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Warmth.background)
        } else {
            Button {
                showModelSettings = true
            } label: {
                Text("Connect").frame(maxWidth: .infinity)
            }
            .buttonStyle(.prominent)
            .controlSize(.large)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    private var handsFreeControls: some View {
        HStack {
            Button("Cancel") { voice.stop() }.frame(minHeight: 44)
            Spacer()
            Button {
                Task {
                    draft = await voice.finish()
                    composerFocused = true
                }
            } label: { Label("Edit", systemImage: "keyboard").frame(minHeight: 44) }
            Spacer()
            Button(action: sendSpoken) {
                Image(systemName: "arrow.up").font(.body.weight(.semibold)).frame(width: 40, height: 40)
            }
            .buttonStyle(.prominentCircle)
            .disabled(voice.speech.transcript.isEmpty)
            .accessibilityLabel(Text("Send"))
            .accessibilityIdentifier("talk.voice.send")
        }
        .padding(.horizontal, 6)
    }

    // MARK: Actions

    private func reload() {
        messages = (try? model.database.messages()) ?? []
        let feedback = (try? model.database.feedback()) ?? []
        ratings = Dictionary(feedback.filter { $0.kind == .reply }.compactMap { item in item.messageID.map { ($0, item.rating) } },
                             uniquingKeysWith: { _, new in new })
        learned = StyleLearner.learned(from: feedback)
        userNote = (try? model.database.document(.userNote))?.content
        understanding = (try? model.database.document(.understanding))?.content
        if checkIn == nil, !sending {
            let asked = Set(feedback.filter { $0.kind == .session }.compactMap(\.messageID))
            checkIn = CheckIn.target(messages: messages, lastAsked: settings.lastCheckInAt, rated: asked)
        }
    }

    /// From a reply's menu. "Not quite" asks why, because the reason is what the mirror can learn from.
    private func rate(_ message: StoredMessage, _ rating: FeedbackRating) {
        if ratings[message.id] == rating {
            try? model.database.removeFeedback(messageID: message.id, kind: .reply)
            reload()
        } else if rating == .good {
            _ = try? model.database.addFeedback(messageID: message.id, kind: .reply, rating: .good, reasons: [], face: settings.face)
            thanked += 1
            reload()
            learnFromFeedback()
        } else {
            askingWhy = FeedbackTarget(messageID: message.id, kind: .reply, rating: rating)
        }
    }

    private func answerCheckIn(_ message: StoredMessage, _ rating: FeedbackRating) {
        settings.lastCheckInAt = Date()
        withAnimation(.smooth) { checkIn = nil }
        if rating == .bad {
            askingWhy = FeedbackTarget(messageID: message.id, kind: .session, rating: rating)
        } else {
            _ = try? model.database.addFeedback(messageID: message.id, kind: .session, rating: rating, reasons: [], face: settings.face)
            thanked += 1
            learnFromFeedback()
        }
    }

    /// In the background: maybe the mirror has enough new feedback to update how it talks with this person.
    private func learnFromFeedback() {
        Task { await model.updateUnderstandingIfDue() }
    }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || photo != nil, !sending else { return }
        guard model.hasAIConsent else {
            askingConsent = true
            return
        }
        guard photo == nil || model.hasPhotoConsent else {
            askingPhotoConsent = true
            return
        }
        guard let message = try? model.database.addMessage(role: .user, content: text, face: settings.face, hadPhoto: photo != nil) else { return }
        draft = ""
        waiting[message.id] = photo
        if let photo { try? model.chatPhotos.save(photo.small, for: message.id) }
        photo = nil
        reload()
        await requestReply(for: message)
    }

    private func retry(_ message: StoredMessage) async {
        try? model.database.setMessageStatus(id: message.id, status: .ok)
        reload()
        await requestReply(for: message)
    }

    private func delete(_ message: StoredMessage) {
        try? model.database.deleteMessage(id: message.id)
        waiting[message.id] = nil
        model.pruneChatPhotos()
        reload()
    }

    // MARK: Speaking

    private func speak(holding: Bool) {
        guard !sending else { return }
        composerFocused = false
        Task {
            guard await voice.begin(holding: holding) else {
                photoProblem = voice.speech.state == .denied
                    ? "Microphone or speech recognition is off for MirrorSoul. You can type instead, or turn them on in Settings."
                    : "Listening isn't possible right now."
                voice.stop()
                return
            }
        }
    }

    private func released() {
        guard voice.release() else { return }
        if voice.cancelling { voice.stop() } else { sendSpoken() }
    }

    private func sendSpoken() {
        Task {
            let words = await voice.finish()
            guard !words.isEmpty else { return }
            draft = words // stays in the field if a question comes first
            await send()
        }
    }

    private func requestReply(for message: StoredMessage) async {
        guard let config = model.consentedLLMConfig else {
            try? model.database.setMessageStatus(id: message.id, status: .failed)
            reload()
            return
        }
        sending = true
        defer { sending = false }
        let history = (try? model.database.messages(limit: 60)) ?? messages
        let system = PromptBuilder.systemPrompt(persona: model.persona, face: settings.face, style: learned,
                                                userNote: userNote, understanding: understanding,
                                                language: PromptBuilder.language(of: history))
        let request = PromptBuilder.chatMessages(system: system, history: history, photo: waiting[message.id].map { (message.id, $0.jpeg) }
                                                    ?? PromptBuilder.recentPhoto(in: history, load: model.chatPhotos.load))
        do {
            let reply = try await model.chatClient.complete(request, config: config, temperature: 0.7)
            waiting[message.id] = nil // follow-ups use the small copy
            let (text, asked) = TalkRequest.split(reply)
            _ = try? model.database.addMessage(role: .assistant, content: text.isEmpty ? String(localized: "Here it is. Have a look before you save it.") : text,
                                               face: settings.face)
            self.request = asked
        } catch {
            try? model.database.setMessageStatus(id: message.id, status: .failed)
            if waiting[message.id] != nil, case LLMError.server(let code)? = error as? LLMError, (400..<500).contains(code) {
                photoProblem = "This model may not be able to see photos. Choose another one in Settings."
            }
        }
        reload()
    }
}

// MARK: - Rows

private struct MessageRow: View {
    var message: StoredMessage
    @Environment(AppModel.self) private var model
    @State private var photo: UIImage?
    var rating: FeedbackRating?
    var onEventTap: () -> Void
    var onFailedTap: () -> Void
    var onRate: (FeedbackRating) -> Void

    /// Inline Markdown (bold, italics, links) from the model; plain text if it doesn't parse.
    private func thumb(_ value: FeedbackRating, _ symbol: String, _ label: LocalizedStringKey) -> some View {
        let chosen = rating == value
        return Button { onRate(value) } label: {
            Image(systemName: chosen ? symbol + ".fill" : symbol)
                .font(.footnote)
                .foregroundStyle(chosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 40, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressableCard)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    var body: some View {
        switch message.role {
        case .event:
            Button(action: onEventTap) {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                    Text(message.content)
                    Image(systemName: "chevron.right").imageScale(.small)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(Warmth.soft, in: Capsule())
            }
            .buttonStyle(.pressableCard)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("talk.saved")
        case .user:
            VStack(alignment: .trailing, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    Spacer(minLength: 48)
                    if message.status == .failed {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(.red)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if message.hadPhoto {
                            Color.clear.frame(width: 0, height: 0).task(id: message.id) {
                                photo = model.chatPhotos.load(message.id).flatMap(UIImage.init)
                            }
                        }
                        if let photo {
                            Image(uiImage: photo)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 220, maxHeight: 260)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .padding(.horizontal, -6)
                                .accessibilityLabel(Text("Photo"))
                                .accessibilityIdentifier("talk.photo.sent")
                        } else if message.hadPhoto {
                            Label("Photo", systemImage: "photo").font(.footnote).foregroundStyle(.secondary)
                        }
                        if !message.content.isEmpty { Text(message.content) }
                    }
                        .lineSpacing(3)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Warmth.mainSoft, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .textSelection(.enabled)
                }
                if message.status == .failed {
                    Button(action: onFailedTap) {
                        Text("Not sent · Retry")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                }
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    // The mirror speaks in serif with generous leading: it reads like a letter, not a chat bot.
                    Text(Self.markdown(message.content))
                        .font(.system(.body, design: .serif))
                        .lineSpacing(5)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Warmth.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Warmth.line, lineWidth: 0.5))
                        // Long-press: copy.
                        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .contextMenu {
                            Button { UIPasteboard.general.string = message.content } label: { Label("Copy", systemImage: "doc.on.doc") }
                        }
                    Spacer(minLength: 48)
                }
                // Two quiet thumbs under every reply: visible enough to be used, light enough not to nag.
                HStack(spacing: 0) {
                    thumb(.good, "hand.thumbsup", "Felt right")
                    thumb(.bad, "hand.thumbsdown", "Not quite")
                }
                .padding(.leading, 4)
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: rating)
        }
    }
}

/// The records behind a "Saved to …" line.
private struct SavedFromTalkView: View {
    var message: StoredMessage
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [RecordEntry]?

    var body: some View {
        NavigationStack {
            Group {
                if let entries {
                    if entries.count == 1 {
                        EntryDetailView(entryID: entries[0].id)
                    } else if entries.isEmpty {
                        EmptyStateView(text: "This record no longer exists.")
                    } else {
                        List(entries) { entry in
                            NavigationLink(value: entry) {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.body).lineLimit(2)
                                        if !entry.facts.isEmpty {
                                            Text(verbatim: entry.facts).font(.footnote).foregroundStyle(.secondary)
                                        }
                                    }
                                } icon: { Image(systemName: entry.category.symbol).foregroundStyle(entry.category.tint) }
                            }
                            .listRowBackground(Warmth.card)
                        }
                        .warmPage()
                        .navigationTitle(Text(message.content))
                        .navigationBarTitleDisplayMode(.inline)
                    }
                }
            }
            .navigationDestination(for: RecordEntry.self) { EntryDetailView(entryID: $0.id) }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .task(id: model.revision) { entries = (try? model.database.entries(savedWith: message.id)) ?? [] }
    }
}

struct EventLine: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
    }
}

private struct TypingIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack {
            TimelineView(.animation(minimumInterval: 0.1, paused: reduceMotion)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { index in
                        Circle()
                            .frame(width: 7, height: 7)
                            .opacity(reduceMotion ? 0.6 : 0.3 + 0.5 * (0.5 + 0.5 * sin(t * 4 - Double(index) * 0.8)))
                    }
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Warmth.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Warmth.line, lineWidth: 0.5))
            Spacer()
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Mirror is replying"))
    }
}

/// The first thing you see: someone is here. A greeting for the hour, one soft line, no instructions.
private struct ChatGreeting: View {
    var body: some View {
        VStack(spacing: 18) {
            BreathingMark()
            VStack(spacing: 8) {
                Text(Date.greetingKey)
                    .font(.system(.title2, design: .serif).weight(.medium))
                Text("I'm here. Say anything.")
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Feedback

struct FeedbackTarget: Identifiable {
    var messageID: String
    var kind: FeedbackKind
    var rating: FeedbackRating
    var id: String { messageID + kind.rawValue }
}

/// "Not quite": what was off. Choosing nothing still records that it didn't feel right.
private struct FeedbackReasonSheet: View {
    var onDone: ([FeedbackReason]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<FeedbackReason> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("What was off?")
                .font(.system(.title3, design: .serif).weight(.medium))
            FlowLayout(spacing: 8) {
                ForEach(FeedbackReason.allCases) { reason in
                    ToggleChip(title: Text(reason.label), symbol: "circle", color: .accentColor, isOn: chosen.contains(reason)) {
                        chosen.formSymmetricDifference([reason])
                    }
                }
            }
            Text("Your mirror adjusts to what you choose. It stays on this phone.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button {
                onDone(FeedbackReason.allCases.filter(chosen.contains))
                dismiss()
            } label: { Text("Done").frame(maxWidth: .infinity) }
            .buttonStyle(.prominent)
        }
        .padding(20)
        .background(Warmth.background.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: chosen)
    }
}

/// After a pause, now and then: how did the last conversation feel?
private struct CheckInCard: View {
    var onAnswer: (FeedbackRating) -> Void
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("How did our last talk feel?")
                    .font(.system(.subheadline, design: .serif).weight(.medium))
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Not now"))
            }
            HStack(spacing: 8) {
                answer("Helped", .good)
                answer("Okay", .okay)
                answer("Not really", .bad)
            }
        }
        .warmCard(padding: 14)
    }

    private func answer(_ title: LocalizedStringKey, _ rating: FeedbackRating) -> some View {
        Button { onAnswer(rating) } label: {
            Text(title).font(.subheadline).frame(maxWidth: .infinity, minHeight: 36)
                .background(Warmth.soft, in: Capsule())
        }
        .buttonStyle(.pressableCard)
    }
}
