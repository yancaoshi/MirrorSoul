import Foundation

/// What money was spent on. `rawValue` is stored in `entries.data`.
enum SpendCategory: String, CaseIterable, Identifiable, Sendable, Codable {
    case food, transport, shopping, home, fun, health, other

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .food: "Food"
        case .transport: "Transport"
        case .shopping: "Shopping"
        case .home: "Home"
        case .fun: "Leisure"
        case .health: "Medical"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .food: "fork.knife"
        case .transport: "tram"
        case .shopping: "bag"
        case .home: "house"
        case .fun: "ticket"
        case .health: "cross.case"
        case .other: "ellipsis.circle"
        }
    }

    /// Only for words no model has read; the model understands any language.
    var keywords: [String] {
        switch self {
        case .food: ["lunch", "dinner", "breakfast", "brunch", "coffee", "tea", "food", "meal", "snack", "grocer", "restaurant", "takeout", "pizza"]
        case .transport: ["taxi", "uber", "lyft", "metro", "subway", "bus", "train", "flight", "parking", "fuel", "gas", "toll"]
        case .shopping: ["clothes", "shoes", "shopping", "amazon", "jacket", "furniture"]
        case .home: ["rent", "mortgage", "electricity", "utilities", "internet", "phone bill", "water bill"]
        case .fun: ["movie", "game", "concert", "ticket", "travel", "hotel", "bar", "subscription", "netflix"]
        case .health: ["doctor", "hospital", "medicine", "pharmacy", "dentist", "gym"]
        case .other: []
        }
    }
}

/// The columns of one ledger record.
struct LedgerData: Codable, Equatable, Sendable {
    var amount: Decimal?
    var income: Bool = false
    var spend: SpendCategory = .other
    /// What it was paid with or received into, in the user's words ("Visa"). Nil = not said.
    var account: String?

    /// "35", or "+9,000" for income. Just the number: people know what they paid in.
    var amountText: String? { amount.map { (income ? "+" : "") + $0.money } }

    var json: String? {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    static func decode(_ json: String?) -> LedgerData? {
        json.flatMap { try? JSONDecoder().decode(LedgerData.self, from: Data($0.utf8)) }
    }

    /// Read from the words themselves, for records the model didn't structure (typed, or saved earlier).
    static func parse(_ text: String) -> LedgerData {
        let lower = text.lowercased()
        let income = ["salary", "income", "refund", "received", "earned", "got paid", "paycheck", "bonus"]
            .contains { lower.contains($0) }
        let spend = SpendCategory.allCases.first { category in category.keywords.contains { lower.contains($0) } } ?? .other
        return LedgerData(amount: amount(in: lower), income: income, spend: income ? .other : spend,
                          account: accounts.first { lower.contains($0.lowercased()) })
    }

    /// Only for words the model never read; the model takes any account the user names.
    private static let accounts = ["Credit card", "Debit card", "Cash", "PayPal", "Apple Pay", "Google Pay", "Venmo", "Visa", "Mastercard", "Amex"]

    /// The number that is money: one marked with a currency, else the last one that isn't a date, time or count.
    static func amount(in text: String) -> Decimal? {
        let plain = text.replacingOccurrences(of: "(?<=\\d),(?=\\d{3})", with: "", options: .regularExpression)
        let marked = [#"[$€£¥]\s*(\d+(?:\.\d+)?)"#, #"(\d+(?:\.\d+)?)\s*(?:dollars?|bucks|euros?|pounds?|usd|eur|gbp)\b"#]
        let bare = [#"(?<![\d.:])(\d+(?:\.\d+)?)(?![\d.:]|\s*(?:st|nd|rd|th|am|pm|o'clock|people|friends|hours?|minutes?|mins?|days?|weeks?|months?|years?|times|cups?|km|miles?)\b)"#]
        for patterns in [marked, bare] {
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      let match = regex.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)).last,
                      let range = Range(match.range(at: 1), in: plain) else { continue }
                return Decimal(string: String(plain[range]), locale: Locale(identifier: "en_US_POSIX"))
            }
        }
        return nil
    }
}

extension Decimal {
    /// "35", "1,280.5"
    var money: String { formatted(.number.precision(.fractionLength(0...2))) }
}

extension RecordEntry {
    /// Stored columns, or read from the text.
    var ledger: LedgerData { LedgerData.decode(data) ?? LedgerData.parse(body) }
}

extension Sequence where Element == RecordEntry {
    var spent: Decimal { reduce(0) { $0 + ($1.ledger.income ? 0 : $1.ledger.amount ?? 0) } }
    var earned: Decimal { reduce(0) { $0 + ($1.ledger.income ? $1.ledger.amount ?? 0 : 0) } }
}

/// The period a calendar or a filter covers.
enum RecordPeriod: String, CaseIterable, Identifiable {
    case week, month, year
    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    var component: Calendar.Component {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    /// "Dec 21 – 27", "December 2026", "2026"
    func title(of interval: DateInterval, calendar: Calendar = .current) -> String {
        switch self {
        case .week:
            let last = calendar.date(byAdding: .day, value: 6, to: interval.start) ?? interval.start
            return (interval.start..<last).formatted(.interval.month(.abbreviated).day())
        case .month: return interval.start.formatted(.dateTime.year().month(.wide))
        case .year: return interval.start.formatted(.dateTime.year())
        }
    }

    /// The whole week, month or year that holds `date`, in the user's calendar.
    func interval(containing date: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: component, for: date) ?? DateInterval(start: calendar.startOfDay(for: date), duration: 86_400)
    }
}
