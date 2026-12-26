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

    var keywords: [String] {
        switch self {
        case .food: ["饭", "餐", "吃", "咖啡", "奶茶", "外卖", "水果", "面", "水", "菜", "lunch", "dinner", "breakfast", "coffee", "food", "meal", "snack", "grocer"]
        case .transport: ["打车", "地铁", "公交", "车费", "高铁", "机票", "加油", "停车", "taxi", "uber", "metro", "bus", "train", "flight", "parking", "fuel"]
        case .shopping: ["买衣", "衣服", "鞋", "包", "网购", "淘宝", "京东", "clothes", "shoes", "shopping", "amazon"]
        case .home: ["房租", "水电", "电费", "物业", "网费", "话费", "rent", "electricity", "utilities", "internet", "phone bill"]
        case .fun: ["电影", "游戏", "演出", "门票", "旅游", "酒吧", "会员", "movie", "game", "concert", "ticket", "travel", "bar", "subscription"]
        case .health: ["医院", "药", "挂号", "体检", "看病", "doctor", "hospital", "medicine", "pharmacy", "dentist"]
        case .other: []
        }
    }
}

/// The columns of one ledger record.
struct LedgerData: Codable, Equatable, Sendable {
    var amount: Decimal?
    var income: Bool = false
    var spend: SpendCategory = .other

    var json: String? {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    static func decode(_ json: String?) -> LedgerData? {
        json.flatMap { try? JSONDecoder().decode(LedgerData.self, from: Data($0.utf8)) }
    }

    /// Read from the words themselves, for records the model didn't structure (typed, or saved earlier).
    static func parse(_ text: String) -> LedgerData {
        let lower = text.lowercased()
        let income = ["工资", "收入", "收到", "奖金", "退款", "报销", "salary", "income", "refund", "received", "earned", "got paid"]
            .contains { lower.contains($0) }
        let spend = SpendCategory.allCases.first { category in category.keywords.contains { lower.contains($0) } } ?? .other
        return LedgerData(amount: amount(in: lower), income: income, spend: income ? .other : spend)
    }

    /// The number that is money: one marked with a currency, else the last one that isn't a date, time or count.
    static func amount(in text: String) -> Decimal? {
        let plain = text.replacingOccurrences(of: "(?<=\\d),(?=\\d{3})", with: "", options: .regularExpression)
        let marked = [#"[¥￥$€£]\s*(\d+(?:\.\d+)?)"#, #"(\d+(?:\.\d+)?)\s*(?:元|块|rmb|usd|dollars?|yuan|euros?)"#]
        let bare = [#"(?<![\d.:])(\d+(?:\.\d+)?)(?![\d.:]|\s*(?:点|月|日|号|个|人|次|小时|分|公里|km|天|年|岁|杯|am|pm|hours?|days?))"#]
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
    /// "35", "1,280.5": no currency sign, since people write whatever currency they mean.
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

    /// The whole week, month or year that holds `date`, in the user's calendar.
    func interval(containing date: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: component, for: date) ?? DateInterval(start: calendar.startOfDay(for: date), duration: 86_400)
    }
}
