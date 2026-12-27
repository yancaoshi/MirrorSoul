import Foundation

/// Statistics for any category, worked out on the device from what was read into records (PRD C9).
/// Nothing here knows what a "weight" is: the kind of a measure decides how it is shown.
struct StatSeries: Identifiable, Equatable, Sendable {
    struct Point: Identifiable, Equatable, Sendable {
        var id: String
        var entryID: String
        var date: Date
        var value: Decimal
        /// For labels: the word itself, and `value` is 1.
        var text: String? = nil
        var number: Double { NSDecimalNumber(decimal: value).doubleValue }
    }

    var name: String
    var unit: String?
    var kind: Measure.Kind
    /// Oldest first.
    var points: [Point]

    var id: String { name.lowercased() + "|" + (kind == .label ? "label" : MeasureUnit.family(unit)) }

    func points(in interval: DateInterval) -> [Point] {
        points.filter { $0.date >= interval.start && $0.date < interval.end }
    }
}

struct StatBucket: Identifiable, Equatable, Sendable {
    var start: Date
    var total: Decimal
    var id: Date { start }
    var number: Double { NSDecimalNumber(decimal: total).doubleValue }
}

struct StatShare: Identifiable, Equatable, Sendable {
    var key: String
    var spent: Decimal
    var earned: Decimal = 0
    var id: String { key }
}

enum Stats {
    /// Every measure in these records, most recently used first. Merged names count as one, in the unit used last.
    static func series(in entries: [RecordEntry], catalog: MeasureCatalog = MeasureCatalog()) -> [StatSeries] {
        var found: [String: StatSeries] = [:]
        for entry in entries.sorted(by: { $0.occurredAt < $1.occurredAt }) {
            for (index, measure) in entry.measures.enumerated() {
                var series = StatSeries(name: catalog.resolve(measure.name), unit: measure.unit, kind: measure.kind, points: [])
                if let earlier = found[series.id] {
                    series.points = earlier.points.map { point in
                        var point = point
                        point.value = MeasureUnit.convert(point.value, from: earlier.unit, to: series.unit)
                        return point
                    }
                }
                series.points.append(.init(id: "\(entry.id)-\(index)", entryID: entry.id, date: entry.occurredAt,
                                           value: measure.value ?? 1, text: measure.text))
                found[series.id] = series // the latest name and kind win
            }
        }
        return found.values.sorted { a, b in
            let (x, y) = (a.points.last!.date, b.points.last!.date)
            return x == y ? a.name < b.name : x > y
        }
    }

    /// Two levels in the same unit that are nearly always said together (blood pressure) share a chart.
    static func grouped(_ series: [StatSeries]) -> [[StatSeries]] {
        var groups: [[StatSeries]] = []
        for item in series {
            let ids = Set(item.points.map(\.entryID))
            let match = groups.firstIndex { group in
                guard group.count == 1, let other = group.first, item.kind == .level, other.kind == .level,
                      item.unit != nil, item.unit == other.unit else { return false }
                let otherIDs = Set(other.points.map(\.entryID))
                return Double(ids.intersection(otherIDs).count) >= 0.8 * Double(ids.union(otherIDs).count)
            }
            if let match {
                // The higher one first, as people say it: 128 over 82.
                groups[match] = (groups[match] + [item]).sorted { $0.points.last!.value > $1.points.last!.value }
            } else {
                groups.append([item])
            }
        }
        return groups
    }

    /// Sums per day (week, month) or per month (year). Empty days are left out; the chart shows the gap.
    static func buckets(_ values: [(date: Date, value: Decimal)], period: RecordPeriod, calendar: Calendar = .current) -> [StatBucket] {
        let unit: Calendar.Component = period == .year ? .month : .day
        return Dictionary(grouping: values) { calendar.dateInterval(of: unit, for: $0.date)?.start ?? $0.date }
            .map { StatBucket(start: $0.key, total: $0.value.reduce(0) { $0 + $1.value }) }
            .sorted { $0.start < $1.start }
    }

    /// The period before, cut to the same number of days while the current one is still running,
    /// so the 5th is never compared with a whole month.
    static func previous(of interval: DateInterval, period: RecordPeriod, now: Date = Date(),
                         calendar: Calendar = .current) -> (interval: DateInterval, isPartial: Bool) {
        let start = calendar.date(byAdding: period.component, value: -1, to: interval.start) ?? interval.start
        guard now >= interval.start, now < interval.end else { return (DateInterval(start: start, end: interval.start), false) }
        let days = (calendar.dateComponents([.day], from: interval.start, to: now).day ?? 0) + 1
        let end = calendar.date(byAdding: .day, value: days, to: start) ?? interval.start
        return (DateInterval(start: start, end: min(end, interval.start)), true)
    }

    /// Spending by what it was for, largest first.
    static func bySpend(_ entries: [RecordEntry]) -> [StatShare] {
        shares(entries, includesIncome: false) { $0.spend.rawValue }
    }

    /// Money out and in per account, busiest first. An empty key = no account was said.
    static func byAccount(_ entries: [RecordEntry]) -> [StatShare] {
        shares(entries, includesIncome: true) { $0.account ?? "" }
    }

    private static func shares(_ entries: [RecordEntry], includesIncome: Bool,
                               key: (LedgerData) -> String) -> [StatShare] {
        var result: [String: StatShare] = [:]
        for data in entries.map(\.ledger) where includesIncome || !data.income {
            guard let amount = data.amount else { continue }
            var share = result[key(data)] ?? StatShare(key: key(data), spent: 0)
            if data.income { share.earned += amount } else { share.spent += amount }
            result[share.key] = share
        }
        return result.values.sorted { a, b in
            let (x, y) = (a.spent + a.earned, b.spent + b.earned)
            return x == y ? a.key < b.key : x > y
        }
    }

    static func hasAny(_ entries: [RecordEntry]) -> Bool {
        entries.contains { $0.category == .ledger ? $0.ledger.amount != nil : !$0.measures.isEmpty }
    }
}
