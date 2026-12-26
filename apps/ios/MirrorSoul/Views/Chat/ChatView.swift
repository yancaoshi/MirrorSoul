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
            .background(Warmth.background.ignoresSafeArea())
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
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Say what's on your mind", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($composerFocused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Warmth.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Warmth.line, lineWidth: 0.5))
                Button {
                    Task { await send() }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.prominentCircle)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                .accessibilityLabel(Text("Send"))
            }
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
        guard !text.isEmpty, !sending else { return }
        guard model.hasAIConsent else {
            askingConsent = true
            return
        }
        draft = ""
        guard let message = try? model.database.addMessage(role: .user, content: text, face: settings.face) else { return }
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
        reload()
    }

    private func requestReply(for message: StoredMessage) async {
        guard let config = model.consentedLLMConfig else {
            try? model.database.setMessageStatus(id: message.id, status: .failed)
            reload()
            return
        }
        sending = true
        defer { sending = false }
        let system = PromptBuilder.systemPrompt(persona: model.persona, face: settings.face, style: learned,
                                                userNote: userNote, understanding: understanding)
        let history = (try? model.database.messages(limit: 60)) ?? messages
        let request = PromptBuilder.chatMessages(system: system, history: history)
        do {
            let reply = try await model.chatClient.complete(request, config: config, temperature: 0.7)
            _ = try? model.database.addMessage(role: .assistant, content: reply, face: settings.face)
        } catch {
            try? model.database.setMessageStatus(id: message.id, status: .failed)
        }
        reload()
    }
}

// MARK: - Rows

private struct MessageRow: View {
    var message: StoredMessage
    var rating: FeedbackRating?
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
            EventLine(text: message.content)
        case .user:
            VStack(alignment: .trailing, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    Spacer(minLength: 48)
                    if message.status == .failed {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(.red)
                            .accessibilityHidden(true)
                    }
                    Text(message.content)
                        .lineSpacing(3)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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
