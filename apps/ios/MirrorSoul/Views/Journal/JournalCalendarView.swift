import SwiftUI

/// Journal as a month calendar (PRD C1a). Each day shows what it holds: coloured category dots
/// in the grid, the day's records as readable cards below. Everything you recorded that day
/// appears here, not only journal text. The grid stays pinned; the cards scroll.
struct JournalCalendarView: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [RecordEntry] = []
    @State private var month = Date().startOfMonth
    @State private var forward = true
    @State private var selected = Calendar.current.startOfDay(for: Date())
    @State private var composing = false
    @State private var pendingDelete: RecordEntry?

    private var byDay: [Date: [RecordEntry]] {
        Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.occurredAt) }
    }

    private var monthEntries: [RecordEntry] {
        entries.filter { Calendar.current.isDate($0.occurredAt, equalTo: month, toGranularity: .month) }
    }

    private func shiftMonth(_ value: Int) {
        guard let next = Calendar.current.date(byAdding: .month, value: value, to: month),
              next <= Date().startOfMonth else { return }
        forward = value > 0
        withAnimation(.smooth(duration: 0.32)) { month = next }
    }

    private var dayEntries: [RecordEntry] {
        (byDay[selected] ?? []).sorted { $0.occurredAt < $1.occurredAt }
    }

    var body: some View {
        VStack(spacing: 0) {
            MonthHeader(month: $month, forward: $forward, entryCount: monthEntries.count,
                        dayCount: Set(monthEntries.map { Calendar.current.startOfDay(for: $0.occurredAt) }).count)
            MonthGrid(month: month, byDay: byDay, selected: $selected)
                .id(month)
                .transition(.asymmetric(
                    insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                .padding(.horizontal, 12)
                .clipped()
                .gesture(
                    DragGesture(minimumDistance: 24)
                        .onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            shiftMonth(value.translation.width < 0 ? 1 : -1)
                        }
                )
            Divider().padding(.top, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(selected.fullDayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .padding(.top, 14)
                    if dayEntries.isEmpty {
                        EmptyDay(isFuture: selected > Date(), onWrite: { composing = true })
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    } else {
                        ForEach(dayEntries) { entry in
                            NavigationLink(value: entry) {
                                DayEntryCard(entry: entry)
                            }
                            .buttonStyle(.pressableCard)
                            .transition(.opacity.combined(with: .offset(y: 12)))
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
                .padding(.bottom, 24)
                .animation(.smooth(duration: 0.3), value: selected)
                .animation(.smooth(duration: 0.3), value: dayEntries.map(\.id))
            }
        }
        .background(Warmth.background.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: selected)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: month)
        .onChange(of: month) { _, newMonth in
            // Keep the selection inside the visible month so the cards always match the grid.
            if !Calendar.current.isDate(selected, equalTo: newMonth, toGranularity: .month) {
                selected = Calendar.current.isDate(Date(), equalTo: newMonth, toGranularity: .month)
                    ? Calendar.current.startOfDay(for: Date())
                    : newMonth
            }
        }
        .navigationDestination(for: RecordEntry.self) { entry in
            EntryDetailView(entryID: entry.id)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    composing = true
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel(Text("Compose"))
            }
        }
        .sheet(isPresented: $composing) {
            ComposeView(category: .journal, day: selected)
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
            entries = (try? model.database.entries()) ?? []
        }
    }
}

// MARK: - Month header

private struct MonthHeader: View {
    @Binding var month: Date
    @Binding var forward: Bool
    var entryCount: Int
    var dayCount: Int

    private var canGoForward: Bool { month < Date().startOfMonth }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(month, format: .dateTime.year().month(.wide))
                    .font(.title2.weight(.semibold))
                    .contentTransition(.numericText(value: month.timeIntervalSince1970))
                // A summary, not a score: no streaks, nothing to fail.
                Text("\(dayCount) days · \(entryCount) records")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .opacity(entryCount > 0 ? 1 : 0)
            }
            Spacer()
            if month < Date().startOfMonth {
                Button {
                    forward = true
                    withAnimation(.smooth(duration: 0.32)) { month = Date().startOfMonth }
                } label: {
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
                Button {
                    shift(-1)
                } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text("Previous month"))
                Button {
                    shift(1)
                } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled(!canGoForward)
                .accessibilityLabel(Text("Next month"))
            }
            .font(.body.weight(.semibold))
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    private func shift(_ value: Int) {
        guard let next = Calendar.current.date(byAdding: .month, value: value, to: month) else { return }
        forward = value > 0
        withAnimation(.smooth(duration: 0.32)) { month = next }
    }
}

// MARK: - Grid

private struct MonthGrid: View {
    var month: Date
    var byDay: [Date: [RecordEntry]]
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
                        DayCell(day: day, entries: byDay[day] ?? [], isSelected: calendar.isDate(day, inSameDayAs: selected)) {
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
                HStack(spacing: 3) {
                    ForEach(dots) { category in
                        Circle().fill(category.tint).frame(width: 5, height: 5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(height: 5)
                .animation(.smooth, value: dots)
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
    var onWrite: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: isFuture ? "sparkles" : "leaf")
                .font(.title2)
                .foregroundStyle(.tint)
            Text(isFuture ? "Not here yet." : "Nothing on this day")
                .font(.callout)
                .foregroundStyle(.secondary)
            if !isFuture {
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
