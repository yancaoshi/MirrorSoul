import SwiftUI
import UniformTypeIdentifiers

/// Settings → Your data → Import: notes and journals from other apps (PRD E7). Nothing leaves the phone.
struct ImportView: View {
    @Environment(AppModel.self) private var model
    @State private var picking = false
    @State private var working = false
    @State private var found: [ImportedRecord] = []
    @State private var skippedFiles = 0
    @State private var category: RecordCategory = .journal
    @State private var problem: LocalizedStringKey?
    @State private var done: AppModel.ImportResult?

    private var types: [UTType] {
        [.plainText, .commaSeparatedText, .json, .zip] + ["md", "markdown"].compactMap { UTType(filenameExtension: $0) }
    }

    var body: some View {
        Form {
            Group {
                if let done {
                    result(done)
                } else if found.isEmpty {
                    guide
                } else {
                    preview
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
                }
            }
            .listRowBackground(Warmth.card)
        }
        .warmPage()
        .animation(.smooth, value: found.count)
        .animation(.smooth, value: done)
        .navigationTitle(Text("Import"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { button.padding(.horizontal, 20).padding(.bottom, 12) }
        .fileImporter(isPresented: $picking, allowedContentTypes: types, allowsMultipleSelection: true) { picked in
            if case .success(let urls) = picked { read(urls) }
        }
        #if DEBUG
        .task { if let sample = DeveloperLaunchOptions.sampleImport { found = sample; choose() } }
        #endif
    }

    private var guide: some View {
        Section {
            Label { Text("Markdown or plain text") } icon: { Image(systemName: "doc.text") }
            Label { Text("Tables (CSV), also spending") } icon: { Image(systemName: "tablecells") }
            Label { Text("Day One (JSON)") } icon: { Image(systemName: "book") }
        } header: {
            Text("What can be read")
        } footer: {
            Text("One file, several, or a .zip. Each entry keeps its own date. Photos are not imported. Everything is read on this phone.")
        }
    }

    @ViewBuilder private var preview: some View {
        let undated = found.filter { !$0.hasDate }.count
        Section {
            LabeledContent { Text(found.count, format: .number) } label: { Text("Records") }
                .accessibilityIdentifier("import.count")
            if let first = found.map(\.date).min(), let last = found.map(\.date).max() {
                LabeledContent {
                    Text(verbatim: "\(first.formatted(date: .abbreviated, time: .omitted)) – \(last.formatted(date: .abbreviated, time: .omitted))")
                } label: { Text("Dates") }
            }
            Picker("Save to", selection: $category) {
                ForEach(RecordCategory.allCases.filter { $0 != .todo }) { Text($0.title).tag($0) }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if undated > 0 { Text("\(undated) records have no date of their own and get the date of their file.") }
                if skippedFiles > 0 { Text("\(skippedFiles) files couldn't be read and are left out.") }
            }
        }
        Section("First few") {
            ForEach(Array(found.prefix(4).enumerated()), id: \.offset) { _, record in
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.date, format: .dateTime.year().month().day().hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                    if let ledger = record.ledger, category == .ledger, let amount = ledger.amountText {
                        Text(verbatim: amount).font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    Text(record.body).font(.system(.subheadline, design: .serif)).lineLimit(3)
                }
            }
        }
    }

    private func result(_ done: AppModel.ImportResult) -> some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                Text("\(done.added) records imported").font(.system(.title3, design: .serif))
                    .accessibilityIdentifier("import.done")
                if done.alreadyHere > 0 {
                    Text("\(done.alreadyHere) were already here.").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            if done.added > 0 {
                Button("Undo import", role: .destructive) {
                    model.undoImport(done)
                    self.done = nil
                }
            }
        }
    }

    @ViewBuilder private var button: some View {
        if done != nil {
            Button { done = nil } label: { Text("Import more").frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.large)
        } else if found.isEmpty {
            Button { picking = true } label: {
                Group { if working { ProgressView() } else { Text("Choose files") } }.frame(maxWidth: .infinity)
            }
            .buttonStyle(.prominent)
            .disabled(working)
        } else {
            HStack(spacing: 12) {
                Button { found = [] } label: { Text("Cancel").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                Button(action: save) { Text("Import").frame(maxWidth: .infinity) }
                    .buttonStyle(.prominent)
                    .accessibilityIdentifier("import.save")
            }
            .controlSize(.large)
        }
    }

    /// Spending goes to the ledger, everything else to the journal, until the user says otherwise.
    private func choose() {
        category = found.filter { $0.ledger != nil }.count * 2 > found.count ? .ledger : .journal
    }

    private func read(_ urls: [URL]) {
        problem = nil
        working = true
        Task {
            defer { working = false }
            let outcome = await Task.detached { () -> (records: [ImportedRecord], failures: [JournalImport.Failure]) in
                var records: [ImportedRecord] = [], failures: [JournalImport.Failure] = []
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
                    do {
                        records += try JournalImport.read(Data(contentsOf: url, options: .mappedIfSafe), name: url.lastPathComponent, fileDate: date)
                    } catch {
                        failures.append(error as? JournalImport.Failure ?? .unsupported)
                    }
                }
                return (records.sorted { $0.date > $1.date }, failures)
            }.value
            found = outcome.records
            skippedFiles = outcome.records.isEmpty ? 0 : outcome.failures.count
            choose()
            if outcome.records.isEmpty {
                problem = switch outcome.failures.first {
                case .missingColumns: "This table needs a column named “date”, and one named “text”, “description” or “amount”."
                case .nothingFound: "Nothing to import was found in this file."
                case .tooLarge: "This file is too large."
                default: "This kind of file can't be read."
                }
            }
        }
    }

    private func save() {
        do {
            done = try model.importRecords(found, into: category)
            found = []
        } catch {
            problem = "Nothing was imported. Try again."
        }
    }
}
