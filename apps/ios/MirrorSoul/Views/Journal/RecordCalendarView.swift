import SwiftUI

/// A calendar of records by week, month or year (PRD C1a). The Journal tab shows every category
/// ("what did that day hold?"); a category view shows its own, and Ledger shows what was spent.
struct RecordCalendarView: View {
    /// Nil = every category.
    var category: RecordCategory? = nil
    /// Category views have their own input bar.
    var showsComposeButton = true

    @Environment(AppModel.self) private var model
    @AppStorage("ms.calendar.period") private var period: RecordPeriod = .month
    @State private var entries: [RecordEntry] = []
    /// Any day inside the period on screen.
    @State private var anchor = Calendar.current.startOfDay(for: Date())
    @State private var forward = true
    @State private var selected = Calendar.current.startOfDay(for: Date())
    @State private var composing = false
    @State private var pendingDelete: RecordEntry?

    private var calendar: Calendar { .current }
    private var isLedger: Bool { category == .ledger }
    private var interval: DateInterval { period.interval(containing: anchor) }
    private var month: Date { anchor.startOfMonth }

    private var byDay: [Date: [RecordEntry]] {
        Dictionary(grouping: entries) { calendar.startOfDay(for: $0.occurredAt) }
    }

    private var shown: [RecordEntry] {
        entries.filter { $0.occurredAt >= interval.start && $0.occurredAt < interval.end }
    }

    private var canGoForward: Bool { interval.end <= Date() }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Period", selection: $period.animation(.smooth)) {
                ForEach(RecordPeriod.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            PeriodHeader(title: title, summary: summary, canGoForward: canGoForward,
                         showsToday: !(Date() >= interval.start && Date() < interval.end),
                         shift: shift, today: goToday)
            content
                .id("\(period.rawValue)-\(interval.start.timeIntervalSince1970)")
                .transition(.asymmetric(
                    insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .opacity))
                .gesture(
                    DragGesture(minimumDistance: 24)
                        .onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            shift(value.translation.width < 0 ? 1 : -1)
                        }
                )
        }
        .background(Warmth.background.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: selected)
        .sensoryFeedback(.selection, trigger: period)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: interval.start)
        .navigationDestination(for: RecordEntry.self) { entry in
            EntryDetailView(entryID: entry.id)
        }
        .toolbar {
            if showsComposeButton {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        composing = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel(Text("Compose"))
                }
            }
        }
        .sheet(isPresented: $composing) {
            ComposeView(category: category ?? .journal, day: selected)
        }
        .confirmationDialog(Text("Delete this record?"), isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { entry in
            Button("Delete", role: .destructive) {
                try? model.database.deleteEntries(ids: [entry.id])
                model.didChangeData()
            }
        } message: { _ in
            Text("This can't be undone.")
        }
        .task(id: model.revision) {
            entries = (try? model.database.entries(in: category)) ?? []
        }
    }

    // MARK: The three views

    @ViewBuilder private var content: some View {
        switch period {
        case .month:
            VStack(spacing: 0) {
                MonthGrid(month: month, byDay: byDay, showsTotals: isLedger, selected: $selected)
                    .padding(.horizontal, 12)
                Divider().padding(.top, 8)
                cards(for: [selected])
            }
        case .week:
            VStack(spacing: 0) {
                WeekStrip(start: interval.start, byDay: byDay, showsTotals: isLedger, selected: $selected)
                    .padding(.horizontal, 12)
                Divider().padding(.top, 8)
                // The whole week, newest day first; tapping a day above narrows to it.
                cards(for: weekDays)
            }
        case .year:
            ScrollView {
                YearGrid(year: interval.start, byDay: byDay, tint: category?.tint ?? .accentColor) { picked in
                    anchor = picked
                    selected = picked
                    withAnimation(.smooth) { period = .month }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private var weekDays: [Date] {
        if calendar.isDate(selected, equalTo: anchor, toGranularity: .weekOfYear), selectedByTap { return [selected] }
        return (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
            .filter { byDay[$0] != nil }
    }

    /// In the week view, a tapped day (not today's default) narrows the list.
    private var selectedByTap: Bool { !calendar.isDate(selected, inSameDayAs: anchor) }

    private func cards(for days: [Date]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if days.isEmpty {
                    EmptyDay(isFuture: false, onWrite: showsComposeButton ? { composing = true } : nil, title: "Nothing this week")
                }
                ForEach(days, id: \.self) { day in
                    let items = (byDay[day] ?? []).sorted { $0.occurredAt < $1.occurredAt }
                    HStack {
                        Text(day.fullDayTitle)
                        Spacer()
                        if isLedger, !items.isEmpty { Text(items.spent.money).monospacedDigit() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                    if items.isEmpty {
                        EmptyDay(isFuture: day > Date(), onWrite: showsComposeButton ? { composing = true } : nil)
                    }
                    ForEach(items) { entry in
                        NavigationLink(value: entry) {
                            DayEntryCard(entry: entry)
                        }
                        .buttonStyle(.pressableCard)
                        .contextMenu {
                            Button(role: .destructive) {
                                pendingDelete = entry
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 24)
            .animation(.smooth(duration: 0.3), value: days)
        }
    }

    // MARK: Header text and movement

    private var title: String {
        switch period {
        case .week:
            let last = calendar.date(byAdding: .day, value: 6, to: interval.start) ?? interval.start
            return (interval.start..<last).formatted(.interval.month(.abbreviated).day())
        case .month: return interval.start.formatted(.dateTime.year().month(.wide))
        case .year: return interval.start.formatted(.dateTime.year())
        }
    }

    private var summary: String {
        guard !shown.isEmpty else { return " " }
        if isLedger {
            let spent = String(localized: "Spent \(shown.spent.money)")
            return shown.earned > 0 ? "\(spent) · \(String(localized: "Income \(shown.earned.money)"))" : spent
        }
        let days = Set(shown.map { calendar.startOfDay(for: $0.occurredAt) }).count
        return String(localized: "\(days) days · \(shown.count) records")
    }

    private func shift(_ value: Int) {
        guard value < 0 || canGoForward,
              let next = calendar.date(byAdding: period.component, value: value, to: interval.start) else { return }
        move(to: next, forward: value > 0)
    }

    private func goToday() { move(to: Date(), forward: true) }

    private func move(to date: Date, forward: Bool) {
        self.forward = forward
        withAnimation(.smooth(duration: 0.32)) {
            anchor = calendar.startOfDay(for: date)
            // Keep the selection inside the period, so the cards match the grid.
            let range = period.interval(containing: anchor)
            selected = (Date() >= range.start && Date() < range.end) ? calendar.startOfDay(for: Date()) : calendar.startOfDay(for: range.start)
            if period == .week { anchor = selected }
        }
    }
}

// MARK: - Header

private struct PeriodHeader: View {
    var title: String
    var summary: String
    var canGoForward: Bool
    var showsToday: Bool
    var shift: (Int) -> Void
    var today: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .contentTransition(.numericText())
                // A summary, not a score: no streaks, nothing to fail.
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer()
            if showsToday {
                Button(action: today) {
                    Text("Today")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Warmth.soft, in: Capsule())
                }
                .buttonStyle(.pressableCard)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
            HStack(spacing: 4) {
                Button { shift(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text("Previous"))
                Button { shift(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled(!canGoForward)
                .accessibilityLabel(Text("Next"))
            }
            .font(.body.weight(.semibold))
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
}

// MARK: - Week

private struct WeekStrip: View {
    var start: Date
    var byDay: [Date: [RecordEntry]]
    var showsTotals: Bool
    @Binding var selected: Date

    private var days: [Date] { (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) } }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { day in
                VStack(spacing: 2) {
                    Text(day, format: .dateTime.weekday(.narrow))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    DayCell(day: day, entries: byDay[day] ?? [], showsTotals: showsTotals,
                            isSelected: Calendar.current.isDate(day, inSameDayAs: selected)) { selected = day }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Year

/// Twelve small months: a day's square is deeper the more it holds. Tap a month to open it.
private struct YearGrid: View {
    var year: Date
    var byDay: [Date: [RecordEntry]]
    var tint: Color
    var onPick: (Date) -> Void

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 3)

    private var months: [Date] { (0..<12).compactMap { calendar.date(byAdding: .month, value: $0, to: year) } }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(months, id: \.self) { month in
                let count = byDay.filter { calendar.isDate($0.key, equalTo: month, toGranularity: .month) }.values.reduce(0) { $0 + $1.count }
                Button { onPick(month) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(month, format: .dateTime.month(.abbreviated))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.primary)
                        MiniMonth(month: month, byDay: byDay, tint: tint)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.pressableCard)
                .disabled(month > Date())
                .opacity(month > Date() ? 0.4 : 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(month, format: .dateTime.month(.wide)))
                .accessibilityValue(Text("\(count) records"))
            }
        }
    }
}

private struct MiniMonth: View {
    var month: Date
    var byDay: [Date: [RecordEntry]]
    var tint: Color

    var body: some View {
        let calendar = Calendar.current
        let days = calendar.range(of: .day, in: .month, for: month)?.count ?? 30
        let leading = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        Canvas { context, size in
            let cell = size.width / 7
            for offset in 0..<days {
                guard let day = calendar.date(byAdding: .day, value: offset, to: month) else { continue }
                let index = leading + offset
                let rect = CGRect(x: CGFloat(index % 7) * cell, y: CGFloat(index / 7) * cell, width: cell, height: cell).insetBy(dx: 1, dy: 1)
                let count = byDay[day]?.count ?? 0
                let color: Color = count == 0 ? Warmth.line : tint.opacity(min(1, 0.35 + Double(count) * 0.2))
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
            }
        }
        .aspectRatio(7.0 / 6.0, contentMode: .fit)
        .padding(.horizontal, 4) // small enough for all twelve months on one screen
    }
}

// MARK: - Grid

private struct MonthGrid: View {
    var month: Date
    var byDay: [Date: [RecordEntry]]
    var showsTotals = false
    @Binding var selected: Date

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    /// Leading blanks, then every day of the month.
    private var cells: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let weekday = calendar.component(.weekday, from: month)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        let days = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
        return Array(repeating: nil, count: leading) + days
    }

    var body: some View {
        VStack(spacing: 4) {
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(height: 22)
                }
            }
            .accessibilityHidden(true)
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        DayCell(day: day, entries: byDay[day] ?? [], showsTotals: showsTotals, isSelected: calendar.isDate(day, inSameDayAs: selected)) {
                            selected = day
                        }
                    } else {
                        Color.clear.frame(height: 52)
                    }
                }
            }
        }
    }
}

private struct DayCell: View {
    var day: Date
    var entries: [RecordEntry]
    var showsTotals = false
    var isSelected: Bool
    var onTap: () -> Void

    @Environment(AppSettings.self) private var settings
    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var isFuture: Bool { day > Date() }

    /// Up to three distinct categories, most recorded first.
    private var dots: [RecordCategory] {
        let counts = Dictionary(grouping: entries, by: \.category).mapValues(\.count)
        return counts.sorted { $0.value == $1.value ? $0.key.rawValue < $1.key.rawValue : $0.value > $1.value }
            .prefix(3).map(\.key)
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 4) {
                Text(verbatim: String(Calendar.current.component(.day, from: day)))
                    .font(.callout.weight(isSelected || isToday ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Spectrum.onFillColor(at: settings.hue) : (isFuture ? Color.secondary.opacity(0.5) : Color.primary))
                    .frame(width: 32, height: 32)
                    .background {
                        Circle().fill(Spectrum.fillColor(at: settings.hue)).scaleEffect(isSelected ? 1 : 0.4).opacity(isSelected ? 1 : 0)
                        if isToday && !isSelected {
                            Circle().strokeBorder(.tint, lineWidth: 1.5)
                        }
                    }
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isSelected)
                if showsTotals {
                    Text(entries.isEmpty ? " " : entries.spent.money)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(entries.spent == 0 ? Color.secondary : RecordCategory.ledger.tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                } else {
                HStack(spacing: 3) {
                    ForEach(dots) { category in
                        Circle().fill(category.tint).frame(width: 5, height: 5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(height: 5)
                .animation(.smooth, value: dots)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).month().day()))
        .accessibilityValue(entries.isEmpty ? Text("Nothing on this day") : Text("\(entries.count) records"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Day content

private struct DayEntryCard: View {
    var entry: RecordEntry

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: entry.category.symbol)
                .font(.callout)
                .foregroundStyle(entry.category.tint)
                .frame(width: 34, height: 34)
                .background(entry.category.tint.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(entry.category.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(entry.category.tint)
                    Spacer()
                    Text(entry.occurredAt, format: .dateTime.hour().minute())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if entry.category == .ledger, let amount = entry.ledger.amount {
                    Text(verbatim: (entry.ledger.income ? "+" : "") + amount.money)
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(entry.ledger.income ? Color.green : Color.primary)
                }
                Text(entry.body)
                    .font(.system(.body, design: .serif))
                    .lineSpacing(4)
                    .foregroundStyle(.primary)
                    .lineLimit(5)
                    .multilineTextAlignment(.leading)
            }
        }
        .warmCard()
    }
}

private struct EmptyDay: View {
    var isFuture: Bool
    var onWrite: (() -> Void)?
    var title: LocalizedStringKey = "Nothing on this day"

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: isFuture ? "sparkles" : "leaf")
                .font(.title2)
                .foregroundStyle(.tint)
            Text(isFuture ? "Not here yet." : title)
                .font(.callout)
                .foregroundStyle(.secondary)
            if !isFuture, let onWrite {
                Button("Write", action: onWrite)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }
}

// MARK: - Dates

extension Date {
    /// Year, month and day in the current calendar: the key for "same local day".
    var dayKey: DateComponents {
        Calendar.current.dateComponents([.year, .month, .day], from: self)
    }

    var startOfMonth: Date {
        let calendar = Calendar.current
        return calendar.date(from: calendar.dateComponents([.year, .month], from: self)) ?? self
    }

    /// "Today · Wed, Dec 24" style title for the calendar's day section.
    var fullDayTitle: String {
        let date = formatted(.dateTime.weekday(.wide).month(.wide).day())
        if Calendar.current.isDateInToday(self) { return "\(String(localized: "Today")) · \(date)" }
        if Calendar.current.isDateInYesterday(self) { return "\(String(localized: "Yesterday")) · \(date)" }
        return date
    }
}
