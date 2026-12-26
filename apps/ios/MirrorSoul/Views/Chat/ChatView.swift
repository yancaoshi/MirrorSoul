import SwiftUI

/// The single conversation (PRD §4.1 slot 1, B1–B5, B7a).
struct ChatView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    @State private var messages: [StoredMessage] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var showModelSettings = false
    @State private var faceHint: MirrorFace?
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
                            MessageRow(message: message) {
                                failedSelection = message
                            }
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
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Mirror face", selection: Binding(get: { settings.face }, set: { settings.face = $0 })) {
                        ForEach(MirrorFace.allCases) { face in
                            Text(face.title).tag(face)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 300)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) { composer }
            .overlay(alignment: .top) {
                if let faceHint {
                    Text(faceHint.blurb)
                        .font(.footnote)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .sensoryFeedback(.selection, trigger: settings.face)
            .sensoryFeedback(.impact(flexibility: .soft), trigger: messages.last?.id)
            .onChange(of: settings.face) { _, newFace in
                faceSwitched(to: newFace)
            }
            .task(id: model.revision) { reload() }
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
        if model.hasAPIKey {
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
    }

    private func faceSwitched(to face: MirrorFace) {
        if !messages.isEmpty {
            _ = try? model.database.addMessage(role: .event, content: String(localized: "\(String(localized: face.title)) from here"), face: face)
            reload()
        }
        if !settings.seenFaces.contains(face.rawValue) {
            settings.seenFaces.insert(face.rawValue)
            withAnimation { faceHint = face }
            Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                withAnimation { faceHint = nil }
            }
        }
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
        let system = PromptBuilder.systemPrompt(persona: model.persona, face: settings.face)
        let history = (try? model.database.messages(limit: 60)) ?? messages
        let request = PromptBuilder.chatMessages(system: system, history: history)
        do {
            let reply = try await model.client.complete(request, config: config, temperature: 0.7)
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
    var onFailedTap: () -> Void

    /// Inline Markdown (bold, italics, links) from the model; plain text if it doesn't parse.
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
            HStack {
                // The mirror speaks in serif with generous leading: it reads like a letter, not a chat bot.
                Text(Self.markdown(message.content))
                    .font(.system(.body, design: .serif))
                    .lineSpacing(5)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Warmth.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Warmth.line, lineWidth: 0.5))
                    .textSelection(.enabled)
                Spacer(minLength: 48)
            }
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
