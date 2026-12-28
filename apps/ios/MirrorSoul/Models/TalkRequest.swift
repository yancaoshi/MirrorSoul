import Foundation

/// What the mirror hands over when it is asked to save or remind (persona: "Saving something for them").
/// The marks at the end of a reply are taken out before it is shown or stored; the note goes to the review sheet.
struct TalkRequest: Identifiable, Equatable {
    var note: String
    /// Reminders go straight to their category; anything else is filed like a jot.
    var category: RecordCategory?
    var id: String { note }

    private static let mark = try! NSRegularExpression(pattern: #"\[\[\s*(save|remind)\s*:(.*?)\]\]"#,
                                                       options: [.caseInsensitive, .dotMatchesLineSeparators])

    static func split(_ reply: String) -> (text: String, request: TalkRequest?) {
        let all = NSRange(reply.startIndex..., in: reply)
        let marks = mark.matches(in: reply, range: all).compactMap { match -> (kind: String, note: String)? in
            guard let kind = Range(match.range(at: 1), in: reply), let note = Range(match.range(at: 2), in: reply) else { return nil }
            let text = reply[note].trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : (reply[kind].lowercased(), text)
        }
        let text = mark.stringByReplacingMatches(in: reply, range: all, withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !marks.isEmpty else { return (text, nil) }
        return (text, TalkRequest(note: marks.map(\.note).joined(separator: "\n"),
                                  category: marks.allSatisfy { $0.kind == "remind" } ? .todo : nil))
    }
}
