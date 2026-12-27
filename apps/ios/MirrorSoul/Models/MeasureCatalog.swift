import Foundation

/// Units that can be converted into each other, worked out on the device, never by the model.
/// Units it doesn't know ("cups", "mg/dL") stay as they are and only match themselves.
enum MeasureUnit {
    private static let known: [String: (family: String, unit: Dimension)] = {
        var result: [String: (String, Dimension)] = [:]
        func add(_ family: String, _ unit: Dimension, _ names: String...) { for name in names { result[name] = (family, unit) } }
        add("mass", UnitMass.kilograms, "kg", "kgs", "kilo", "kilos", "kilogram", "kilograms")
        add("mass", UnitMass.grams, "g", "gram", "grams")
        add("mass", UnitMass.pounds, "lb", "lbs", "pound", "pounds")
        add("length", UnitLength.kilometers, "km", "kms", "kilometer", "kilometers", "kilometre", "kilometres")
        add("length", UnitLength.meters, "m", "meter", "meters", "metre", "metres")
        add("length", UnitLength.centimeters, "cm", "centimeter", "centimeters")
        add("length", UnitLength.miles, "mi", "mile", "miles")
        add("length", UnitLength.feet, "ft", "foot", "feet")
        add("length", UnitLength.inches, "in", "inch", "inches")
        add("time", UnitDuration.hours, "h", "hr", "hrs", "hour", "hours")
        add("time", UnitDuration.minutes, "min", "mins", "minute", "minutes")
        add("time", UnitDuration.seconds, "s", "sec", "secs", "second", "seconds")
        add("temperature", UnitTemperature.celsius, "°c", "c", "celsius")
        add("temperature", UnitTemperature.fahrenheit, "°f", "f", "fahrenheit")
        add("volume", UnitVolume.liters, "l", "liter", "liters", "litre", "litres")
        add("volume", UnitVolume.milliliters, "ml", "milliliter", "milliliters")
        add("energy", UnitEnergy.kilocalories, "kcal", "cal", "calories")
        add("energy", UnitEnergy.kilojoules, "kj", "kilojoules")
        return result
    }()

    private static func normal(_ unit: String?) -> String { (unit ?? "").trimmingCharacters(in: .whitespaces).lowercased() }

    /// Same family = one line in a chart.
    static func family(_ unit: String?) -> String { known[normal(unit)]?.family ?? normal(unit) }

    static func convert(_ value: Decimal, from: String?, to: String?) -> Decimal {
        guard normal(from) != normal(to), let a = known[normal(from)], let b = known[normal(to)], a.family == b.family, a.unit != b.unit
        else { return value }
        var result = Decimal(Measurement(value: NSDecimalNumber(decimal: value).doubleValue, unit: a.unit).converted(to: b.unit).value)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &result, 2, .plain)
        return rounded
    }
}

/// What the user decided about names: which mean the same thing, and which only look alike.
/// Applied when reading, so records keep their own words and every merge can be undone.
struct MeasureCatalog: Codable, Equatable, Sendable {
    /// Lowercased name → the name it counts under.
    private(set) var aliases: [String: String] = [:]
    /// Pairs the user keeps apart, lowercased and sorted, joined with a tab.
    private(set) var apart: Set<String> = []

    func resolve(_ name: String) -> String { aliases[name.lowercased()] ?? name }

    /// Names counted under `name`.
    func names(under name: String) -> [String] { aliases.filter { $0.value.lowercased() == name.lowercased() }.keys.sorted() }

    mutating func merge(_ name: String, into kept: String) {
        let kept = resolve(kept), old = name.lowercased()
        guard old != kept.lowercased() else { return }
        for (alias, target) in aliases where target.lowercased() == old { aliases[alias] = kept }
        aliases[old] = kept
        aliases[kept.lowercased()] = nil
        apart.remove(Self.pair(name, kept))
    }

    mutating func keepApart(_ a: String, _ b: String) { apart.insert(Self.pair(a, b)) }

    /// Undoes every merge into `name`, and doesn't suggest them again.
    mutating func split(_ name: String) {
        for alias in names(under: name) {
            aliases[alias] = nil
            keepApart(alias, name)
        }
    }

    func areApart(_ a: String, _ b: String) -> Bool { apart.contains(Self.pair(a, b)) }

    private static func pair(_ a: String, _ b: String) -> String { [a.lowercased(), b.lowercased()].sorted().joined(separator: "\t") }

    var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func decode(_ json: String?) -> MeasureCatalog {
        json.flatMap { try? JSONDecoder().decode(MeasureCatalog.self, from: Data($0.utf8)) } ?? MeasureCatalog()
    }
}

/// Two names that may be the same thing: "Weight" and "Body weight". Only suggested; the user decides.
struct MergeSuggestion: Identifiable, Equatable {
    /// The more used name.
    var kept: String
    var other: String
    var id: String { kept + "\t" + other }

    static func find(in series: [StatSeries], catalog: MeasureCatalog) -> MergeSuggestion? {
        for (index, a) in series.enumerated() {
            for b in series.dropFirst(index + 1) {
                guard (a.kind == .label) == (b.kind == .label), MeasureUnit.family(a.unit) == MeasureUnit.family(b.unit),
                      a.name.lowercased() != b.name.lowercased(), alike(a.name, b.name), !catalog.areApart(a.name, b.name),
                      // Said together in one record = two different things.
                      Set(a.points.map(\.entryID)).isDisjoint(with: b.points.map(\.entryID)) else { continue }
                return a.points.count >= b.points.count ? .init(kept: a.name, other: b.name) : .init(kept: b.name, other: a.name)
            }
        }
        return nil
    }

    /// One name's words are all in the other's.
    private static func alike(_ a: String, _ b: String) -> Bool {
        func words(_ name: String) -> Set<String> {
            Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        }
        let (x, y) = (words(a), words(b))
        return !x.isEmpty && !y.isEmpty && (x.isSubset(of: y) || y.isSubset(of: x))
    }
}
