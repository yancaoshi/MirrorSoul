import SwiftUI

/// Settings → Mirror: how the mirror talks, and what it has learned from the user's feedback.
struct MirrorSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var learned: [FeedbackReason] = []
    @State private var ratedCount = 0
    @State private var confirmReset = false
    @State private var userNote = ""
    @State private var understanding = ""
    @State private var hasPrevious = false
    @State private var loaded = false
    @FocusState private var editing: Field?

    private enum Field { case note, understanding }

    var body: some View {
        Form {
            Group {
                Section {
                    ForEach(MirrorFace.allCases) { face in
                        Button {
                            settings.face = face
                        } label: {
                            HStack(alignment: .top, spacing: 14) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(face.title).font(.headline).foregroundStyle(Color.primary)
                                    Text(face.blurb).font(.subheadline).foregroundStyle(Color.secondary)
                                }
                                Spacer()
                                Image(systemName: settings.face == face ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(settings.face == face ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(settings.face == face ? .isSelected : [])
                    }
                } header: {
                    Text("How it talks")
                }
                Section {
                    TextField("For example: don't go easy on me about work.", text: $userNote, axis: .vertical)
                        .lineLimit(2...6)
                        .focused($editing, equals: .note)
                } header: {
                    Text("Tell your mirror")
                } footer: {
                    Text("It reads this before every conversation, and it always comes first.")
                }
                Section {
                    if understanding.isEmpty && editing != .understanding {
                        Text("It writes this from your feedback once there is enough.")
                            .foregroundStyle(.secondary)
                    } else {
                        TextField("", text: $understanding, axis: .vertical)
                            .font(.system(.body, design: .serif))
                            .lineSpacing(4)
                            .focused($editing, equals: .understanding)
                    }
                    if hasPrevious {
                        Button("Undo last update") {
                            try? model.database.undoUnderstanding()
                            model.didChangeData()
                        }
                    }
                } header: {
                    Text("What it understands about talking with you")
                } footer: {
                    Text("Written by your mirror from your feedback. You can change or delete any line.")
                }
                Section {
                    if learned.isEmpty {
                        Text(ratedCount == 0 ? "Tap a thumb under a reply in Talk to say how it felt." : "Nothing to change yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        FlowLayout(spacing: 8) {
                            ForEach(learned) { reason in
                                Text(reason.learned)
                                    .font(.subheadline)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 32)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    if ratedCount > 0 {
                        Button("Start over", role: .destructive) { confirmReset = true }
                    }
                } header: {
                    Text("From your ratings")
                } footer: {
                    Text("Your feedback stays on this phone and only changes how your mirror talks to you.")
                }
            }
            .listRowBackground(Warmth.card)
        }
        .warmPage()
        .navigationTitle(Text("Mirror"))
        .navigationBarTitleDisplayMode(.inline)
        .animation(.smooth, value: settings.face)
        .animation(.smooth, value: learned)
        .sensoryFeedback(.selection, trigger: settings.face)
        .confirmationDialog(Text("Forget what it learned?"), isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                try? model.database.forgetLearned()
                model.didChangeData()
            }
        } message: {
            Text("Your ratings and what it learned from them go. Your conversations and your own note stay.")
        }
        // Saved when a field loses focus and when leaving the page.
        .onChange(of: editing) { old, _ in save(old) }
        .onDisappear { save(.note); save(.understanding) }
        .task(id: model.revision) {
            let feedback = (try? model.database.feedback()) ?? []
            ratedCount = feedback.count
            learned = StyleLearner.learned(from: feedback)
            if editing == nil {
                userNote = (try? model.database.document(.userNote))?.content ?? ""
                understanding = (try? model.database.document(.understanding))?.content ?? ""
            }
            hasPrevious = (try? model.database.document(.understandingPrevious)) != nil
            loaded = true
        }
    }

    private func save(_ field: Field?) {
        guard loaded, let field else { return }
        switch field {
        case .note:
            guard userNote.trimmingCharacters(in: .whitespacesAndNewlines) != ((try? model.database.document(.userNote))?.content ?? "") else { return }
            try? model.database.setDocument(.userNote, String(userNote.prefix(500)), origin: .user)
        case .understanding:
            guard understanding.trimmingCharacters(in: .whitespacesAndNewlines) != ((try? model.database.document(.understanding))?.content ?? "") else { return }
            try? model.database.setDocument(.understanding, understanding, origin: .user)
        }
        model.didChangeData()
    }
}
