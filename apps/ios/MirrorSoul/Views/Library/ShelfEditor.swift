import SwiftUI

/// A new place in Library, or changes to one: name, picture, colour and the tags it gathers (PRD C2).
struct ShelfEditor: View {
    @State private var shelf: Shelf
    private let isNew: Bool

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var typedTag = ""

    init(_ shelf: Shelf? = nil, tag: String? = nil) {
        isNew = shelf == nil
        _shelf = State(initialValue: shelf ?? Shelf(name: tag ?? "", tags: tag.map { [$0] } ?? []))
    }

    private var name: String { shelf.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Without any tag its own name is the tag.
    private var tags: [String] {
        let chosen = Tags.clean(shelf.tags + typedTag.split(separator: ",").map(String.init))
        return chosen.isEmpty ? Tags.clean([String(name.prefix(30))]) : chosen
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) {
                        Image(systemName: shelf.symbol)
                            .font(.title2)
                            .foregroundStyle(shelf.tint)
                            .frame(width: 52, height: 52)
                            .background(shelf.tint.opacity(0.14), in: Circle())
                            .accessibilityHidden(true)
                        TextField("Name, like Music or Travel", text: $shelf.name)
                            .font(.system(.title3, design: .serif))
                            .textInputAutocapitalization(.words)
                            .accessibilityIdentifier("shelf.name")
                    }
                    .warmCard()
                    HStack(spacing: 0) {
                        ForEach(Shelf.colors.indices, id: \.self) { index in
                            Button { shelf.color = index } label: {
                                Circle().fill(Shelf.colors[index]).frame(width: 26, height: 26)
                                    .padding(4)
                                    .overlay(Circle().strokeBorder(Shelf.colors[index], lineWidth: 2).opacity(shelf.color == index ? 1 : 0))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Color \(index + 1)"))
                            .accessibilityAddTraits(shelf.color == index ? .isSelected : [])
                        }
                    }
                    .warmCard(padding: 8)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 6)], spacing: 6) {
                        ForEach(Shelf.symbols, id: \.self) { symbol in
                            Button { shelf.symbol = symbol } label: {
                                Image(systemName: symbol)
                                    .font(.body)
                                    .foregroundStyle(shelf.symbol == symbol ? shelf.tint : Color.secondary)
                                    .frame(width: 44, height: 44)
                                    .background(shelf.symbol == symbol ? shelf.tint.opacity(0.16) : .clear, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(shelf.symbol == symbol ? .isSelected : [])
                        }
                    }
                    .warmCard(padding: 12)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Tags").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        TagEditor(tags: $shelf.tags, typed: $typedTag)
                        if let first = tags.first {
                            Text("Shows every record with one of these tags. What you add here is tagged “\(first)”.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(20)
                .animation(.smooth(duration: 0.2), value: shelf)
            }
            .background(Warmth.background.ignoresSafeArea())
            .navigationTitle(isNew ? Text("New category") : Text("Edit category"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.isEmpty || tags.isEmpty)
                }
            }
        }
    }

    private func save() {
        var shelf = shelf
        shelf.name = name
        shelf.tags = tags
        model.updateShelves { list in
            if let index = list.shelves.firstIndex(where: { $0.id == shelf.id }) { list.shelves[index] = shelf } else { list.shelves.append(shelf) }
        }
        dismiss()
    }
}
