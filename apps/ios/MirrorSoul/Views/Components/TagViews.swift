import SwiftUI

struct TagChip: View {
    var tag: String
    var count: Int? = nil
    var isOn = false

    var body: some View {
        HStack(spacing: 5) {
            Text(verbatim: tag)
            if let count { Text(verbatim: "\(count)").foregroundStyle(.secondary).monospacedDigit() }
        }
        .font(.subheadline)
        .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .background(Warmth.soft, in: Capsule())
        .overlay(Capsule().strokeBorder(.tint, lineWidth: 1.5).opacity(isOn ? 1 : 0))
        .contentShape(Capsule())
    }
}

/// The tags under a record, quiet enough not to compete with its words.
struct TagLine: View {
    var tags: [String]

    var body: some View {
        Label { Text(verbatim: tags.joined(separator: " · ")) } icon: { Image(systemName: "tag").imageScale(.small) }
            .labelStyle(.titleAndIcon)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .accessibilityLabel(Text("Tags: \(tags.joined(separator: ", "))"))
    }
}

/// Tags as chips that can be taken off, a field for a new one, and the ones used most to tap.
struct TagEditor: View {
    @Binding var tags: [String]
    @Binding var typed: String

    @Environment(AppModel.self) private var model
    @State private var known: [String] = []

    private var suggestions: [String] {
        let start = typed.trimmingCharacters(in: .whitespaces)
        return Array(known.filter { !Tags.contains(tags, $0) && (start.isEmpty || $0.localizedStandardContains(start)) }.prefix(8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !tags.isEmpty {
                FlowLayout {
                    ForEach(tags, id: \.self) { tag in
                        Button {
                            withAnimation(.smooth) { tags.removeAll { $0 == tag } }
                        } label: {
                            HStack(spacing: 6) {
                                Text(verbatim: tag).lineLimit(1)
                                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(Warmth.soft, in: Capsule())
                        }
                        .buttonStyle(.pressableCard)
                        .accessibilityLabel(Text("Remove tag \(tag)"))
                    }
                }
            }
            TextField("Add a tag", text: $typed)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .onSubmit { add(typed) }
                .accessibilityIdentifier("tags.field")
            if tags.count < Tags.maxPerRecord, !suggestions.isEmpty {
                FlowLayout {
                    ForEach(suggestions, id: \.self) { tag in
                        Button { add(tag) } label: {
                            Label { Text(verbatim: tag).lineLimit(1) } icon: { Image(systemName: "plus").imageScale(.small) }
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 34)
                                .overlay(Capsule().strokeBorder(Warmth.line))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.pressableCard)
                        .accessibilityLabel(Text("Add tag \(tag)"))
                    }
                }
            }
        }
        .warmCard()
        .task(id: model.revision) {
            let counted = Tags.counted((try? model.database.entries()) ?? []).map(\.tag)
            known = Tags.merged(model.shelves.shelves.flatMap(\.tags) + counted)
        }
    }

    private func add(_ tag: String) {
        withAnimation(.smooth) { tags = Tags.clean(tags + tag.split(separator: ",").map(String.init)) }
        typed = ""
    }
}
