import SwiftUI

/// A place of its own in Library for one or more tags: "Music", or "Movies" and "Shows" together (PRD C2).
/// Only a way of looking: the records are ordinary ones with a tag, so removing a shelf removes nothing else.
struct Shelf: Codable, Hashable, Identifiable, Sendable {
    var id = UUID().uuidString
    var name: String
    var symbol = "square.stack"
    var color = 0
    /// The first one is put on everything added here.
    var tags: [String]

    func holds(_ entry: RecordEntry) -> Bool { tags.contains { Tags.contains(entry.tags, $0) } }

    static let symbols = ["square.stack", "music.note", "film", "tv", "book", "airplane", "map", "fork.knife", "cup.and.saucer",
                          "person.2", "figure.2.and.child.holdinghands", "pawprint", "lightbulb", "briefcase", "graduationcap", "globe",
                          "camera", "paintbrush", "gamecontroller", "figure.run", "leaf", "house", "car", "bag", "gift", "star",
                          "heart.text.square", "wrench.and.screwdriver", "link", "quote.bubble"]

    /// From the same calculation as the built-in categories.
    static var colors: [Color] { Palette.shelves.map { ThemeStore.shared.palette.ink($0).color } }

    var tint: Color { Self.colors[abs(color) % Self.colors.count] }
}

/// The user's shelves, and the tags they didn't want one for. Kept as JSON in `documents`.
struct ShelfList: Codable, Equatable, Sendable {
    var shelves: [Shelf] = []
    var declined: [String] = []

    /// How many records a tag needs before the app asks, once, whether it should have a shelf.
    static let suggestAt = 10

    func hasShelf(for tag: String) -> Bool { shelves.contains { Tags.contains($0.tags, tag) } }

    func suggestion(in entries: [RecordEntry]) -> String? {
        Tags.counted(entries).first { $0.count >= Self.suggestAt && !hasShelf(for: $0.tag) && !Tags.contains(declined, $0.tag) }?.tag
    }

    var json: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    static func decode(_ json: String?) -> ShelfList {
        json.flatMap { try? JSONDecoder().decode(ShelfList.self, from: Data($0.utf8)) } ?? ShelfList()
    }
}

enum Tags {
    static let maxPerRecord = 8

    static func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    static func contains(_ tags: [String], _ tag: String) -> Bool { tags.contains { same($0, tag) } }

    /// Trimmed, without "#", no doubles, nothing endless.
    static func clean(_ tags: [String]) -> [String] { Array(merged(tags).prefix(maxPerRecord)) }

    static func merged(_ tags: [String]) -> [String] {
        var result: [String] = []
        for tag in tags {
            let plain = tag.trimmingCharacters(in: CharacterSet(charactersIn: "#,;").union(.whitespacesAndNewlines))
            if !plain.isEmpty, plain.count <= 30, !contains(result, plain) { result.append(plain) }
        }
        return result
    }

    /// Every tag with its number of records, most used first; the most common spelling wins.
    static func counted(_ entries: [RecordEntry]) -> [(tag: String, count: Int)] {
        var spellings: [String: [String: Int]] = [:]
        for tag in entries.flatMap(\.tags) {
            spellings[tag.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil), default: [:]][tag, default: 0] += 1
        }
        return spellings.values
            .map { forms in (tag: forms.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }!.key, count: forms.values.reduce(0, +)) }
            .sorted { $0.count == $1.count ? $0.tag < $1.tag : $0.count > $1.count }
    }

    static func json(_ tags: [String]) -> String? {
        tags.isEmpty ? nil : (try? JSONEncoder().encode(tags)).map { String(decoding: $0, as: UTF8.self) }
    }
    static func decode(_ json: String?) -> [String] {
        json.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
    }
}

/// What a list, a calendar or statistics are about: a built-in category or a shelf.
struct RecordScope: Hashable {
    var category: RecordCategory?
    var shelf: Shelf?

    static func category(_ category: RecordCategory) -> RecordScope { .init(category: category) }
    static func shelf(_ shelf: Shelf) -> RecordScope { .init(shelf: shelf) }
    /// A single tag, looked at without having a shelf.
    static func tag(_ tag: String) -> RecordScope { .init(shelf: Shelf(id: "tag." + tag, name: tag, symbol: "number", color: 7, tags: [tag])) }
    static let everything = RecordScope()

    var title: String { shelf?.name ?? category.map { String(localized: $0.title) } ?? "" }
    var symbol: String { shelf?.symbol ?? category?.symbol ?? "square.stack" }
    var tint: Color { shelf?.tint ?? category?.tint ?? .accentColor }
    /// Where something written here goes.
    var addsTo: RecordCategory { category ?? (shelf == nil ? .journal : .notes) }
    var addsTags: [String] { shelf?.tags.first.map { [$0] } ?? [] }

    func entries(in database: AppDatabase) throws -> [RecordEntry] {
        let all = try database.entries(in: category)
        return shelf.map { shelf in all.filter(shelf.holds) } ?? all
    }
}
