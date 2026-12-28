import Charts
import SwiftUI

/// Statistics of one category, shelf or tag (UI_SPEC §4.4e). Ledger: money. Everything else: whatever numbers were said.
struct StatsView: View {
    var scope: RecordScope

    @Environment(AppModel.self) private var model
    @AppStorage(AppConfig.Keys.statsPeriod) private var period: RecordPeriod = .month
    @State private var entries: [RecordEntry] = []
    @State private var anchor = Date()

    private var interval: DateInterval { period.interval(containing: anchor) }
    private var isCurrent: Bool { Date() >= interval.start && Date() < interval.end }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Picker("Period", selection: $period.animation(.smooth)) {
                    ForEach(RecordPeriod.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                PeriodHeader(title: period.title(of: interval), summary: String(localized: "\(shown.count) records"),
                             canGoForward: interval.end <= Date(), showsToday: !isCurrent, shift: shift) {
                    withAnimation(.smooth) { anchor = Date() }
                }
                VStack(spacing: 14) {
                    if let category = scope.category { EarlierRecordsCard(category: category) }
                    if scope.category == .ledger {
                        MoneyStats(entries: entries, interval: interval, period: period)
                    } else {
                        // A shelf can hold money too: what a trip cost.
                        if entries.contains(where: { $0.category == .ledger && $0.ledger.amount != nil }) {
                            MoneyStats(entries: entries.filter { $0.category == .ledger }, interval: interval, period: period)
                        }
                        let catalog = model.measureCatalog
                        let series = Stats.series(in: entries, catalog: catalog)
                        if let suggestion = MergeSuggestion.find(in: series, catalog: catalog) {
                            MergeCard(suggestion: suggestion)
                        }
                        ForEach(Stats.grouped(series), id: \.first?.id) { group in
                            Group {
                                switch group[0].kind {
                                case .sum: SumCard(series: group[0], interval: interval, period: period, tint: scope.tint)
                                case .level: LevelCard(group: group, interval: interval, period: period, tint: scope.tint)
                                case .label: LabelCard(series: group[0], interval: interval, tint: scope.tint)
                                }
                            }
                            .contextMenu { splitButtons(group, catalog) }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 24)
        }
        .background(Warmth.background.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: period)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: interval.start)
        .task(id: model.revision) { entries = (try? scope.entries(in: model.database)) ?? [] }
    }

    /// Only for a card that holds merged names.
    @ViewBuilder private func splitButtons(_ group: [StatSeries], _ catalog: MeasureCatalog) -> some View {
        ForEach(group) { series in
            let names = catalog.names(under: series.name)
            if !names.isEmpty {
                Button {
                    withAnimation(.smooth) { model.updateMeasureCatalog { $0.split(series.name) } }
                } label: {
                    Label("Separate \(names.joined(separator: ", "))", systemImage: "arrow.triangle.branch")
                }
            }
        }
    }

    private var shown: [RecordEntry] { entries.filter { interval.holds($0.occurredAt) } }

    private func shift(_ value: Int) {
        guard value < 0 || interval.end <= Date(),
              let next = Calendar.current.date(byAdding: period.component, value: value, to: interval.start) else { return }
        withAnimation(.smooth) { anchor = next }
    }
}

private extension DateInterval {
    /// The end belongs to the next period.
    func holds(_ date: Date) -> Bool { date >= start && date < end }
}

// MARK: - Earlier records

/// Offers to read numbers out of records saved before the app could.
private struct EarlierRecordsCard: View {
    var category: RecordCategory

    @Environment(AppModel.self) private var model
    @State private var count = 0
    @State private var failed = false
    @State private var askingConsent = false

    var body: some View {
        Group {
            if let left = model.earlierLeft {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Reading earlier records, \(left) left").font(.subheadline)
                }
                .warmCard()
            } else if count > 0, model.canTalk {
                VStack(alignment: .leading, spacing: 10) {
                    Text(failed ? "The model couldn't be reached. \(count) earlier records are left."
                                : "\(count) earlier records may hold numbers that aren't counted yet.")
                        .font(.subheadline)
                    Button(failed ? "Retry" : "Read them") {
                        if model.hasAIConsent { read() } else { askingConsent = true }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("stats.readEarlier")
                }
                .warmCard()
            }
        }
        .task(id: model.revision) { count = model.earlierRecords(in: category).count }
        .aiConsentAlert(isPresented: $askingConsent, declineLabel: "Not now") {
            model.grantAIConsent()
            read()
        }
    }

    private func read() {
        Task { failed = await !model.readEarlierRecords(in: category) }
    }
}

// MARK: - Money

private struct MoneyStats: View {
    var entries: [RecordEntry]
    var interval: DateInterval
    var period: RecordPeriod

    var body: some View {
        let shown = entries.filter { interval.holds($0.occurredAt) }
        let before = Stats.previous(of: interval, period: period)
        let spentBefore = entries.filter { before.interval.holds($0.occurredAt) }.spent
        let spending = shown.map(\.ledger).contains { !$0.income && $0.amount != nil }

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Headline(title: Text("Spent"), value: shown.spent.money)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("stats.spent")
                Spacer()
                if shown.earned > 0 {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Income").font(.footnote).foregroundStyle(.secondary)
                        Text(shown.earned.money).font(.title3.monospacedDigit())
                    }
                }
            }
            if spentBefore > 0 {
                Text(before.isPartial ? "Same days of the previous period: \(spentBefore.money)"
                                      : "Previous period: \(spentBefore.money)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if spending {
                BucketChart(buckets: Stats.buckets(shown.compactMap { entry in
                    let data = entry.ledger
                    guard !data.income, let amount = data.amount else { return nil }
                    return (entry.occurredAt, amount)
                }, period: period), interval: interval, period: period, tint: RecordCategory.ledger.tint) { $0.money }
            }
        }
        .warmCard()

        if spending {
            ShareCard(title: "What it went on", shares: Stats.bySpend(shown)) { key in
                String(localized: (SpendCategory(rawValue: key) ?? .other).title)
            }
        }
        let accounts = Stats.byAccount(shown)
        if accounts.contains(where: { !$0.key.isEmpty }) {
            ShareCard(title: "Accounts", shares: accounts) { $0.isEmpty ? String(localized: "Not said") : $0 }
        }
    }
}

/// Rows with a thin bar each: the length is the share of spending, the number says the amount.
private struct ShareCard: View {
    var title: LocalizedStringKey
    var shares: [StatShare]
    var name: (String) -> String

    var body: some View {
        let largest = shares.map(\.spent).max() ?? 0
        let total = shares.reduce(Decimal(0)) { $0 + $1.spent }
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(.headline, design: .serif))
            ForEach(shares) { share in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: name(share.key)).lineLimit(1)
                        Spacer()
                        if share.earned > 0 {
                            Text(verbatim: "+" + share.earned.money).foregroundStyle(.secondary)
                        }
                        if share.spent > 0 {
                            Text(verbatim: share.spent.money)
                            Text(ratio(share.spent, total), format: .percent.precision(.fractionLength(0)))
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 40, alignment: .trailing)
                        }
                    }
                    .font(.subheadline.monospacedDigit())
                    if share.spent > 0 {
                        GeometryReader { proxy in
                            Capsule().fill(RecordCategory.ledger.tint)
                                .frame(width: max(4, proxy.size.width * ratio(share.spent, largest)))
                        }
                        .frame(height: 6)
                        .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .warmCard()
    }

    private func ratio(_ part: Decimal, _ whole: Decimal) -> Double {
        whole > 0 ? NSDecimalNumber(decimal: part / whole).doubleValue : 0
    }
}

// MARK: - Measures

/// Amounts that add up: bars, the total and a daily average.
private struct SumCard: View {
    var series: StatSeries
    var interval: DateInterval
    var period: RecordPeriod
    var tint: Color

    var body: some View {
        let points = series.points(in: interval)
        let total = points.reduce(Decimal(0)) { $0 + $1.value }
        let days = Set(points.map { Calendar.current.startOfDay(for: $0.date) }).count
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Headline(title: Text(verbatim: series.name), value: text(total))
                Spacer()
                if days > 1 {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Per recorded day").font(.footnote).foregroundStyle(.secondary)
                        Text(verbatim: text(total / Decimal(days))).font(.title3.monospacedDigit())
                    }
                }
            }
            if points.isEmpty {
                NothingHere(last: series.points.last?.date)
            } else {
                BucketChart(buckets: Stats.buckets(points.map { ($0.date, $0.value) }, period: period),
                            interval: interval, period: period, tint: tint, label: text)
            }
        }
        .warmCard()
    }

    private func text(_ value: Decimal) -> String { [value.money, series.unit].compactMap { $0 }.joined(separator: " ") }
}

/// A state that goes up and down: a line, the latest value and the range.
private struct LevelCard: View {
    var group: [StatSeries]
    var interval: DateInterval
    var period: RecordPeriod
    var tint: Color

    @State private var selection: Date?

    /// Two lines need two colours that colour-blind readers can tell apart on the card, by day and by night
    /// (checked with a palette validator); the category tints are too muted for that.
    private static let pair = [Color(light: Color(hex: 0xC24A44), dark: Color(hex: 0xE07A72)),
                               Color(light: Color(hex: 0x2F6FB5), dark: Color(hex: 0x4F94DB))]
    private func color(_ index: Int) -> Color { group.count == 1 ? tint : Self.pair[index] }

    var body: some View {
        let inside = group.map { $0.points(in: interval) }
        let all = inside.flatMap { $0 }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                ForEach(Array(group.enumerated()), id: \.element.id) { index, series in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            if group.count > 1 { Circle().fill(color(index)).frame(width: 8, height: 8) }
                            Text(verbatim: series.name).font(.footnote).foregroundStyle(.secondary)
                        }
                        let current = picked(inside[index]) ?? inside[index].last ?? series.points.last
                        Text(verbatim: [current?.value.money, series.unit].compactMap { $0 }.joined(separator: " "))
                            .font(.system(.title2, design: .serif).weight(.semibold).monospacedDigit())
                            .contentTransition(.numericText())
                        if let low = inside[index].map(\.value).min(), let high = inside[index].map(\.value).max(), low != high {
                            Text(verbatim: "\(low.money) – \(high.money)").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            if all.isEmpty {
                NothingHere(last: group.compactMap { $0.points.last?.date }.max())
            } else {
                if let date = picked(inside[0])?.date ?? inside[0].last?.date {
                    Text(date, format: .dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                }
                chart(inside, all: all)
            }
        }
        .warmCard()
    }

    private func chart(_ inside: [[StatSeries.Point]], all: [StatSeries.Point]) -> some View {
        let numbers = all.map(\.number)
        let low = numbers.min() ?? 0, high = numbers.max() ?? 1
        let room = max((high - low) * 0.2, abs(high) * 0.02, 0.5)
        return Chart {
            ForEach(Array(group.enumerated()), id: \.element.id) { index, series in
                ForEach(inside[index]) { point in
                    LineMark(x: .value("Date", point.date), y: .value(series.name, point.number), series: .value("Name", series.name))
                        .foregroundStyle(color(index))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    // Points mark real readings; with many of them the line is enough.
                    if inside[index].count <= 31 {
                        PointMark(x: .value("Date", point.date), y: .value(series.name, point.number))
                            .foregroundStyle(color(index))
                            .symbolSize(point.id == picked(inside[index])?.id ? 110 : 50)
                            .accessibilityLabel(Text(verbatim: series.name + ", " + point.date.formatted(.dateTime.month().day())))
                            .accessibilityValue(Text(verbatim: [point.value.money, series.unit].compactMap { $0 }.joined(separator: " ")))
                    }
                }
            }
            if let date = picked(inside[0])?.date {
                RuleMark(x: .value("Date", date)).foregroundStyle(.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartYScale(domain: (low - room)...(high + room))
        .chartXSelection(value: $selection)
        .periodAxes(interval: interval, period: period)
        .sensoryFeedback(.selection, trigger: picked(inside[0])?.id)
    }

    /// The reading nearest to the finger.
    private func picked(_ points: [StatSeries.Point]) -> StatSeries.Point? {
        guard let selection else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selection)) < abs($1.date.timeIntervalSince(selection)) }
    }
}

/// States said in words: how often each came up, and the latest.
private struct LabelCard: View {
    var series: StatSeries
    var interval: DateInterval
    var tint: Color

    private struct Count: Identifiable {
        var text: String
        var count: Int
        var id: String { text }
    }

    private func counts(_ points: [StatSeries.Point]) -> [Count] {
        let groups = Dictionary(grouping: points) { ($0.text ?? "").lowercased() }
        let all: [Count] = groups.values.map { Count(text: $0.last?.text ?? "", count: $0.count) }
        return all.sorted { $0.count == $1.count ? $0.text < $1.text : $0.count > $1.count }
    }

    var body: some View {
        let points = series.points(in: interval)
        let latest = points.last ?? series.points.last
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Headline(title: Text(verbatim: series.name), value: latest?.text ?? "")
                Spacer()
                if let date = points.last?.date {
                    Text(date, format: .dateTime.month().day()).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if points.isEmpty {
                NothingHere(last: series.points.last?.date)
            } else if points.count > 1 {
                let counts = counts(points)
                ForEach(counts.prefix(6)) { row($0, largest: counts[0].count) }
            }
        }
        .warmCard()
    }

    private func row(_ item: Count, largest: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(verbatim: item.text).lineLimit(1)
                Spacer()
                Text(verbatim: "\(item.count)").monospacedDigit()
            }
            .font(.subheadline)
            GeometryReader { proxy in
                Capsule().fill(tint).frame(width: max(4, proxy.size.width * CGFloat(item.count) / CGFloat(largest)))
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Weight" and "Body weight": the same thing? Records keep their words either way.
private struct MergeCard: View {
    var suggestion: MergeSuggestion
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Are “\(suggestion.kept)” and “\(suggestion.other)” the same thing?").font(.subheadline)
            HStack(spacing: 10) {
                Button("Merge") { decide { $0.merge(suggestion.other, into: suggestion.kept) } }
                    .accessibilityIdentifier("stats.merge")
                Button("Keep apart") { decide { $0.keepApart(suggestion.kept, suggestion.other) } }
            }
            .buttonStyle(.bordered)
        }
        .warmCard()
    }

    private func decide(_ change: (inout MeasureCatalog) -> Void) {
        withAnimation(.smooth) { model.updateMeasureCatalog(change) }
    }
}

// MARK: - Shared pieces

private struct Headline: View {
    var title: Text
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            title.font(.footnote).foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(.title, design: .serif).weight(.semibold).monospacedDigit())
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

private struct NothingHere: View {
    var last: Date?

    var body: some View {
        Group {
            if let last {
                Text("Nothing in this period. Last recorded \(last.formatted(.dateTime.year().month().day())).")
            } else {
                Text("Nothing in this period.")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// One bar per day, or per month in the year view. Touch a bar to read it.
private struct BucketChart: View {
    var buckets: [StatBucket]
    var interval: DateInterval
    var period: RecordPeriod
    var tint: Color
    var label: (Decimal) -> String

    @State private var selection: Date?

    private var unit: Calendar.Component { period == .year ? .month : .day }

    private var picked: StatBucket? {
        guard let selection else { return nil }
        return buckets.first { Calendar.current.isDate($0.start, equalTo: selection, toGranularity: unit) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Always takes its line, so touching the chart doesn't move it.
            Text(verbatim: picked.map { "\(day($0.start)) · \(label($0.total))" } ?? " ")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Chart(buckets) { bucket in
                BarMark(x: .value("Date", bucket.start, unit: unit), y: .value("Amount", bucket.number), width: .ratio(period == .month ? 0.7 : 0.5))
                    .foregroundStyle(tint.opacity(picked == nil || picked == bucket ? 1 : 0.4))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .accessibilityLabel(Text(verbatim: day(bucket.start)))
                    .accessibilityValue(Text(verbatim: label(bucket.total)))
            }
            .chartXSelection(value: $selection)
            .periodAxes(interval: interval, period: period)
            .sensoryFeedback(.selection, trigger: picked)
        }
    }

    private func day(_ date: Date) -> String {
        period == .year ? date.formatted(.dateTime.month(.wide)) : date.formatted(.dateTime.month().day().weekday())
    }
}

private extension View {
    /// The whole period on the x axis, so an early month looks early; quiet grid lines.
    func periodAxes(interval: DateInterval, period: RecordPeriod) -> some View {
        chartXScale(domain: interval.start...interval.end)
            .chartXAxis {
                switch period {
                case .week:
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                    }
                case .month:
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                        AxisValueLabel(format: .dateTime.day(), centered: false)
                    }
                case .year:
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Warmth.line)
                    AxisValueLabel()
                }
            }
            .chartLegend(.hidden)
            .frame(height: 170)
    }
}
