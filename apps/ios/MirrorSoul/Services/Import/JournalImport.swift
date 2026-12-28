import Foundation

/// One record found in another app's export.
struct ImportedRecord: Equatable, Sendable {
    var body: String
    var date: Date
    /// False when no date was found and the file's own date stands in.
    var hasDate = true
    var ledger: LedgerData?
}

/// Reads notes and journals exported from other apps, on the device (PRD E7): Markdown or plain text, CSV,
/// and Day One's JSON, alone or in a .zip.
enum JournalImport {
    enum Failure: Error, Equatable { case unsupported, nothingFound, missingColumns, tooLarge }

    static let extensions: Set<String> = ["md", "markdown", "txt", "text", "csv", "json"]

    static func read(_ data: Data, name: String, fileDate: Date, calendar: Calendar = .current) throws -> [ImportedRecord] {
        if ZipReader.isZip(data) {
            let files: [(name: String, data: Data)]
            do { files = try ZipReader.files(in: data, extensions: extensions) } catch ZipReader.Failure.tooLarge { throw Failure.tooLarge } catch { throw Failure.unsupported }
            // One odd file (a settings.json, a read-me) doesn't spoil the rest.
            let found = files.flatMap { (try? read($0.data, name: $0.name, fileDate: fileDate, calendar: calendar)) ?? [] }
            guard !found.isEmpty else { throw Failure.nothingFound }
            return found
        }
        let kind = (name as NSString).pathExtension.lowercased()
        guard extensions.contains(kind) else { throw Failure.unsupported }
        let records: [ImportedRecord] = switch kind {
        case "json": try dayOne(data)
        case "csv": try csv(text(data), calendar: calendar)
        default: notes(text(data), name: name, fileDate: fileDate, calendar: calendar)
        }
        guard !records.isEmpty else { throw Failure.nothingFound }
        return records
    }

    static func text(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) ?? "" }
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? ""
        return (text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    // MARK: Day One

    private static func dayOne(_ data: Data) throws -> [ImportedRecord] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let entries = object["entries"] as? [[String: Any]]
        else { throw Failure.unsupported }
        let plain = ISO8601DateFormatter(), precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return entries.compactMap { entry in
            guard let text = entry["text"] as? String, let created = entry["creationDate"] as? String,
                  let date = plain.date(from: created) ?? precise.date(from: created) else { return nil }
            // Pictures are links into Day One, and it escapes punctuation.
            let body = text.replacingOccurrences(of: #"!\[[^\]]*\]\(dayone[^)]*\)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\\([\\.!()\[\]{}#+\-*_>`~|])"#, with: "$1", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return body.isEmpty ? nil : ImportedRecord(body: body, date: date)
        }
    }

    // MARK: Markdown and text

    private static func notes(_ text: String, name: String, fileDate: Date, calendar: Calendar) -> [ImportedRecord] {
        var lines = text.components(separatedBy: "\n")
        var known: Date?
        // Front matter: --- / date: 2024-05-01 / ---
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            for line in lines[1..<end] {
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
                if parts.count == 2, ["date", "created", "created_at"].contains(parts[0].lowercased()) { known = date(in: parts[1], calendar: calendar) }
            }
            lines.removeSubrange(0...end)
        }
        var records: [ImportedRecord] = []
        var current: (date: Date?, lines: [String]) = (nil, [])
        func close() {
            let body = current.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return }
            let found = current.date ?? known ?? date(in: ((name as NSString).lastPathComponent as NSString).deletingPathExtension, calendar: calendar)
            records.append(ImportedRecord(body: body, date: found ?? fileDate, hasDate: found != nil))
        }
        for line in lines {
            if let day = dateLine(line, calendar: calendar) {
                close()
                current = (day, [])
            } else {
                current.lines.append(line)
            }
        }
        close()
        // A title above the first dated entry is not an entry of its own.
        if records.count > 1, records[0].hasDate == false || known == nil, records[0].body.hasPrefix("# "), !records[0].body.contains("\n") {
            records.removeFirst()
        }
        return records
    }

    /// A heading or a line of its own that is only a date (and maybe a time).
    static func dateLine(_ line: String, calendar: Calendar) -> Date? {
        let plain = line.trimmingCharacters(in: CharacterSet(charactersIn: " #*_=-[]\t"))
        guard plain.count >= 8, plain.count <= 50, let (date, length) = dateMatch(in: plain, calendar: calendar),
              Double(length) >= Double(plain.count) * 0.75 else { return nil }
        return date
    }

    static func date(in text: String, calendar: Calendar) -> Date? { dateMatch(in: text, calendar: calendar)?.0 }

    private static let iso = try! NSRegularExpression(pattern: #"(?<!\d)((?:19|20)\d{2})[-/._ ]?(\d{1,2})[-/._ ]?(\d{1,2})(?!\d)(?:[T ,]+(\d{1,2}):(\d{2})(?::\d{2}(?:\.\d+)?)?(Z)?)?"#)

    private static func dateMatch(in text: String, calendar: Calendar) -> (Date, Int)? {
        let all = NSRange(text.startIndex..., in: text)
        if let match = iso.firstMatch(in: text, range: all) {
            func part(_ i: Int) -> Int? { Range(match.range(at: i), in: text).flatMap { Int(text[$0]) } }
            var calendar = calendar
            if match.range(at: 6).location != NSNotFound { calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone }
            let wanted = DateComponents(year: part(1), month: part(2), day: part(3), hour: part(4) ?? 12, minute: part(5) ?? 0)
            guard wanted.isValidDate(in: calendar), let date = calendar.date(from: wanted) else { return nil }
            return (date, match.range.length)
        }
        // "Thursday, December 24, 2026 at 9:41 PM": only with a year, so "Friday" or "5 May" is never guessed.
        guard text.range(of: #"(?:19|20)\d{2}"#, options: .regularExpression) != nil,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let match = detector.firstMatch(in: text, range: all), let date = match.date else { return nil }
        return (date, match.range.length)
    }

    // MARK: CSV

    private static func csv(_ text: String, calendar: Calendar) throws -> [ImportedRecord] {
        let rows = table(text)
        guard let header = rows.first, rows.count > 1 else { throw Failure.nothingFound }
        let names = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        func column(_ wanted: [String]) -> Int? {
            wanted.lazy.compactMap { name in names.firstIndex(of: name) }.first
                ?? wanted.lazy.compactMap { name in names.firstIndex { $0.split { !$0.isLetter }.map(String.init).contains(name) } }.first
        }
        let day = column(["date", "datetime", "timestamp", "created", "time", "day"])
        let words = column(["text", "note", "notes", "entry", "content", "body", "description", "memo", "comment", "details", "payee", "title", "name"])
        let title = column(["title", "name", "payee"])
        let amount = column(["amount", "price", "cost", "total", "sum", "value"])
        guard let day, words != nil || amount != nil else { throw Failure.missingColumns }
        let kind = column(["type", "kind"]), category = column(["category"]), account = column(["account", "wallet", "payment", "card"])

        func cell(_ row: [String], _ index: Int?) -> String? {
            guard let index, row.indices.contains(index) else { return nil }
            let value = row[index].trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        let body = rows.dropFirst()
        let dayFirst = isDayFirst(body.compactMap { cell($0, day) }, calendar: calendar)
        // With both signs in the file, minus is money out; with one, everything is spending unless a type says otherwise.
        let numbers = body.compactMap { cell($0, amount).flatMap(number) }
        let signed = numbers.contains { $0 < 0 } && numbers.contains { $0 > 0 }

        return body.compactMap { row in
            guard let stamp = cell(row, day), let date = csvDate(stamp, dayFirst: dayFirst, calendar: calendar) else { return nil }
            var parts = [title == words ? nil : cell(row, title), cell(row, words)].compactMap { $0 }
            var ledger: LedgerData?
            if amount != nil, let value = cell(row, amount).flatMap(number), value != 0 {
                let type = cell(row, kind)?.lowercased() ?? ""
                let income = type.contains("income") || type.contains("credit") || type.contains("deposit") || (type.isEmpty && signed && value > 0)
                let label = cell(row, category)
                if parts.isEmpty { parts = [label ?? String(localized: income ? "Income" : "Expense")] }
                ledger = LedgerData(amount: abs(value), income: income, spend: income ? .other : spend(label, parts.joined(separator: " ")),
                                    account: cell(row, account))
            }
            guard !parts.isEmpty else { return nil }
            return ImportedRecord(body: parts.joined(separator: "\n"), date: date, ledger: ledger)
        }
    }

    private static func spend(_ label: String?, _ words: String) -> SpendCategory {
        if let label = label?.lowercased(), let exact = SpendCategory(rawValue: label) { return exact }
        let byLabel = LedgerData.parse(label ?? "").spend
        return byLabel == .other ? LedgerData.parse(words).spend : byLabel
    }

    /// "1,280.50", "-35", "$12", "1.280,50", "(35)".
    static func number(_ text: String) -> Decimal? {
        var plain = text.filter { $0.isNumber || ".,-()".contains($0) }
        let negative = plain.contains("-") || plain.hasPrefix("(")
        plain = plain.filter { $0.isNumber || ".,".contains($0) }
        if let comma = plain.lastIndex(of: ","), comma > (plain.lastIndex(of: ".") ?? plain.startIndex), plain.distance(from: comma, to: plain.endIndex) != 4 {
            plain = plain.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        }
        plain = plain.replacingOccurrences(of: ",", with: "")
        guard !plain.isEmpty, let value = Decimal(string: plain, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return negative ? -value : value
    }

    private static let slashed = try! NSRegularExpression(pattern: #"^(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{4}|\d{2})(?:[ ,T]+(\d{1,2}):(\d{2})(?::\d{2})?\s*([AaPp][Mm])?)?"#)

    private static func slashedParts(_ text: String) -> [Int?]? {
        guard let match = slashed.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        var parts = (1...5).map { i in Range(match.range(at: i), in: text).flatMap { Int(text[$0]) } }
        if let half = Range(match.range(at: 6), in: text), let hour = parts[3] {
            parts[3] = hour % 12 + (text[half].lowercased() == "pm" ? 12 : 0)
        }
        return parts
    }

    /// 03/04/2024: the other dates in the column tell which is the day; if none does, the phone's region does.
    private static func isDayFirst(_ stamps: [String], calendar: Calendar) -> Bool {
        for parts in stamps.lazy.compactMap(slashedParts) {
            if let a = parts[0], a > 12 { return true }
            if let b = parts[1], b > 12 { return false }
        }
        return DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: calendar.locale ?? .current)?.hasPrefix("d") ?? false
    }

    private static func csvDate(_ text: String, dayFirst: Bool, calendar: Calendar) -> Date? {
        guard let parts = slashedParts(text), let a = parts[0], let b = parts[1], let year = parts[2] else { return date(in: text, calendar: calendar) }
        let wanted = DateComponents(year: year < 100 ? 2000 + year : year, month: dayFirst ? b : a, day: dayFirst ? a : b, hour: parts[3] ?? 12, minute: parts[4] ?? 0)
        return wanted.isValidDate(in: calendar) ? calendar.date(from: wanted) : nil
    }

    /// Commas, semicolons or tabs; quoted fields may hold line breaks and doubled quotes.
    static func table(_ text: String) -> [[String]] {
        let first = text.prefix { $0 != "\n" }
        var separator: Character = ",", most = 0
        for candidate: Character in [",", ";", "\t"] {
            let count = first.reduce(0) { $1 == candidate ? $0 + 1 : $0 }
            if count > most { (separator, most) = (candidate, count) }
        }
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        var index = text.startIndex
        while index < text.endIndex {
            let c = text[index], next = text.index(after: index)
            if quoted {
                if c == "\"" {
                    if next < text.endIndex, text[next] == "\"" { field.append("\""); index = text.index(after: next); continue }
                    quoted = false
                } else { field.append(c) }
            } else if c == "\"" && field.isEmpty { quoted = true
            } else if c == separator { row.append(field); field = ""
            } else if c == "\n" {
                row.append(field); field = ""
                if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                row = []
            } else { field.append(c) }
            index = next
        }
        row.append(field)
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        return rows
    }
}
