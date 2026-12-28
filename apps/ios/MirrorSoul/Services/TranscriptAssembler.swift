import Foundation

/// Puts together what was said across pauses. After a silence the recognizer starts its text over, so each
/// new text is either a better version of the current stretch or the beginning of the next one.
struct TranscriptAssembler: Equatable {
    private(set) var finished: [String]
    private(set) var current = ""
    /// The last stretch was closed by the recognizer itself; it may still send it again.
    private var justEnded = false

    init(startingWith text: String = "") {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        finished = text.isEmpty ? [] : [text]
    }

    var text: String { (finished + [current]).filter { !$0.isEmpty }.joined(separator: " ") }

    mutating func update(_ new: String, endsStretch: Bool = false) {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        if !new.isEmpty {
            if justEnded, let last = finished.last, Self.continues(last, new) {
                finished.removeLast() // the same stretch once more, corrected or longer
            } else if Self.startsOver(from: current, to: new) {
                finished.append(current)
            }
            current = new
            justEnded = false
        }
        if endsStretch { close(); justEnded = true }
    }

    /// Nothing more belongs to this stretch: the user paused, or a new recognition begins.
    mutating func close() {
        if !current.isEmpty { finished.append(current) }
        current = ""
        justEnded = false
    }

    /// Words, or single characters in languages written without spaces.
    private static func units(_ text: String) -> [String] {
        let plain = text.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        let words = String(plain).split(separator: " ").map(String.init)
        let spaceless = text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
        return spaceless ? words.joined().map(String.init) : words
    }

    private static func continues(_ old: String, _ new: String) -> Bool {
        let a = units(old), b = units(new)
        return b.count >= a.count && zip(a, b).filter(==).count * 2 > a.count
    }

    /// Much shorter and not a trimmed version: a new stretch, not a correction.
    private static func startsOver(from old: String, to new: String) -> Bool {
        let a = units(old), b = units(new)
        guard a.count > 1, b.count * 2 <= a.count else { return false }
        return a.first != b.first || a.count >= 4
    }
}
