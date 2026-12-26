import SwiftUI

/// A pack: only the part you choose, as an encrypted file that merges back in, or as Markdown to read.
struct PackView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = PackSelection()
    @State private var period: Period = .all
    @State private var from = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var to = Date()
    @State private var readable = false
    @State private var counts = (records: 0, messages: 0)
    @State private var saving = false
    @State private var confirmPlain = false
    @State private var plainFile: PlainFile?
    @State private var failed = false

    private enum Period: Hashable { case all, week, month, custom }
    private struct PlainFile: Identifiable { var url: URL; var id: URL { url } }
    private var isEmpty: Bool { counts.records + counts.messages == 0 }

    var body: some View {
        Form {
            Group {
                Section("What") {
                    FlowLayout(spacing: 8) {
                        ForEach(RecordCategory.allCases) { category in
                            ToggleChip(title: Text(category.title), symbol: category.symbol, color: category.tint,
                                       isOn: selection.categories.contains(category)) {
                                selection.categories.formSymmetricDifference([category])
                            }
                            .accessibilityIdentifier("pack.\(category.rawValue)")
                        }
                        ToggleChip(title: Text("Talk"), symbol: "bubble.left", color: .accentColor, isOn: selection.includesConversation) {
                            selection.includesConversation.toggle()
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section("When") {
                    Picker("When", selection: $period.animation(.smooth)) {
                        Text("All").tag(Period.all)
                        Text("7 days").tag(Period.week)
                        Text("30 days").tag(Period.month)
                        Text("Custom").tag(Period.custom)
                    }
                    .pickerStyle(.segmented)
                    if period == .custom {
                        DatePicker("From", selection: $from, in: ...to, displayedComponents: .date)
                        DatePicker("To", selection: $to, in: from...max(from, Date()), displayedComponents: .date)
                    }
                }
                Section("As") {
                    choice("Encrypted", detail: "Opens in MirrorSoul with your passphrase", symbol: "lock.doc", isOn: !readable) { readable = false }
                    choice("Readable", detail: "Plain text anyone can open", symbol: "doc.plaintext", isOn: readable) { readable = true }
                }
                if failed {
                    Label("That didn't work. Your data is untouched. Check free space and try again.", systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.red)
                }
            }
            .listRowBackground(Warmth.card)
        }
        .warmPage()
        .navigationTitle(Text("Pack"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Text("\(counts.records) records · \(counts.messages) messages")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(.smooth, value: counts.records + counts.messages)
                    .accessibilityIdentifier("pack.count")
                Button { if readable { confirmPlain = true } else { saving = true } } label: { Text("Pack").frame(maxWidth: .infinity) }
                    .buttonStyle(.prominent)
                    .disabled(isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Warmth.background)
        }
        .sensoryFeedback(.selection, trigger: selection)
        .sensoryFeedback(.selection, trigger: readable)
        .sheet(isPresented: $saving) {
            SaveFileSheet(title: "Pack", make: { try await model.makePack(chosen, passphrase: $0) })
        }
        .sheet(item: $plainFile) { file in
            ShareSheet(url: file.url) { _ in
                plainFile = nil
                try? FileManager.default.removeItem(at: file.url)
            }
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog(Text("Not encrypted"), isPresented: $confirmPlain, titleVisibility: .visible) {
            Button("Continue") {
                do { plainFile = PlainFile(url: try model.makeReadablePack(chosen)) } catch { failed = true }
            }
        } message: {
            Text("Anyone who gets this file can read it. It can't be restored into the app.")
        }
        .task(id: Trigger(selection: chosen, revision: model.revision)) {
            let content = try? model.database.backupContent(chosen)
            counts = (content?.entries.count ?? 0, content?.messages.filter { $0.role != ChatRole.event.rawValue }.count ?? 0)
        }
    }

    private struct Trigger: Equatable { var selection: PackSelection; var revision: Int }

    /// The selection with its dates resolved to whole local days.
    private var chosen: PackSelection {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func after(_ day: Date) -> Date { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) ?? day }
        var result = selection
        switch period {
        case .all: result.dates = nil
        case .week: result.dates = (calendar.date(byAdding: .day, value: -6, to: today) ?? today)..<after(today)
        case .month: result.dates = (calendar.date(byAdding: .day, value: -29, to: today) ?? today)..<after(today)
        case .custom: result.dates = calendar.startOfDay(for: from)..<max(after(to), after(from))
        }
        return result
    }

    private func choice(_ title: LocalizedStringKey, detail: LocalizedStringKey, symbol: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).foregroundStyle(.tint).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary)
                    Text(detail).font(.footnote).foregroundStyle(Color.secondary)
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A chip that is on or off: filled softly with its colour and a check when on.
struct ToggleChip: View {
    var title: Text
    var symbol: String
    var color: Color
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "checkmark" : symbol)
                    .font(.caption.weight(.semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 16)
                title.font(.subheadline).lineLimit(1)
            }
            .foregroundStyle(isOn ? color : Color.secondary)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(isOn ? color.opacity(0.15) : Warmth.soft, in: Capsule())
            .overlay(Capsule().strokeBorder(isOn ? color.opacity(0.35) : .clear))
        }
        .buttonStyle(.pressableCard)
        .animation(.smooth(duration: 0.2), value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Lays chips out in rows, wrapping when a row is full, so long words and big text sizes never clip.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var origin = CGPoint.zero
        var rowHeight: CGFloat = 0
        return subviews.map { subview in
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + rowHeight + spacing)
                rowHeight = 0
            }
            defer {
                origin.x += size.width + spacing
                rowHeight = max(rowHeight, size.height)
            }
            return CGRect(origin: origin, size: size)
        }
    }
}
