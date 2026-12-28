import XCTest
@testable import MirrorSoul

final class MeasureCatalogTests: XCTestCase {
    private func database(_ days: [[Measure]]) throws -> [RecordEntry] {
        let database = try AppDatabase.inMemory()
        for (index, measures) in days.enumerated() {
            try database.add([RecordDraft(category: .health, body: "x", data: RecordData(measures: measures).json)], source: .manual,
                             occurredAt: Date(timeIntervalSince1970: Double(index) * 86_400))
        }
        return try database.entries()
    }
    private func weight(_ value: Decimal, _ unit: String? = "kg", name: String = "Weight") -> Measure {
        Measure(name: name, value: value, unit: unit, kind: .level)
    }

    func testWordsAndNumbersAreBothRead() throws {
        let draft = try XCTUnwrap(LLMRecordClassifier.parse(#"""
        {"records":[{"category":"health","text":"x","measures":[{"name":"headache","kind":"label","text":"mild"},
         {"name":"Ferritin","value":38,"unit":"ng/mL","kind":"level"},{"name":"nothing","kind":"label"}]}]}
        """#).first)
        XCTAssertEqual(RecordData.decode(draft.data)?.measures, [Measure(name: "Headache", text: "mild", kind: .label),
                                                                 Measure(name: "Ferritin", value: 38, unit: "ng/mL", kind: .level)])
        XCTAssertEqual(draft.preview().facts, "Headache mild · Ferritin 38 ng/mL")
    }

    func testRecordsSavedBeforeLabelsStillOpen() {
        let old = #"{"measures":[{"name":"Weight","value":68.5,"unit":"kg","kind":"level"}]}"#
        XCTAssertEqual(RecordData.decode(old)?.measures, [weight(Decimal(string: "68.5")!)])
    }

    func testUnitsOfOneFamilyShareALineInTheLastUnit() throws {
        let series = Stats.series(in: try database([[weight(70)], [weight(154, "lbs")], [weight(3, "cups", name: "Weight")]]))
        let line = try XCTUnwrap(series.first { $0.unit == "lbs" })
        XCTAssertEqual(line.points.map(\.value), [Decimal(string: "154.32")!, 154])
        XCTAssertEqual(series.count, 2, "an unknown unit is never converted")
        XCTAssertEqual(MeasureUnit.convert(37, from: "°C", to: "F"), Decimal(string: "98.6"))
        XCTAssertEqual(MeasureUnit.convert(5, from: "mg/dL", to: "mmol/L"), 5)
    }

    func testMergingSuggestingAndSplitting() throws {
        let entries = try database([[weight(70)], [weight(71)], [weight(72, name: "Body weight")]])
        var catalog = MeasureCatalog()
        let suggestion = try XCTUnwrap(MergeSuggestion.find(in: Stats.series(in: entries), catalog: catalog))
        XCTAssertEqual(suggestion, MergeSuggestion(kept: "Weight", other: "Body weight"))
        catalog.merge(suggestion.other, into: suggestion.kept)
        let merged = Stats.series(in: entries, catalog: catalog)
        XCTAssertEqual(merged.map(\.name), ["Weight"])
        XCTAssertEqual(merged.first?.points.count, 3)
        XCTAssertEqual(KnownNames(entries: entries, catalog: catalog).measures, ["Weight (kg)"])
        XCTAssertEqual(MeasureCatalog.decode(catalog.json), catalog)
        catalog.split("Weight")
        let split = Stats.series(in: entries, catalog: catalog)
        XCTAssertEqual(split.count, 2)
        XCTAssertNil(MergeSuggestion.find(in: split, catalog: catalog), "not asked again")
    }

    func testMergesChainWithoutLoops() {
        var catalog = MeasureCatalog()
        catalog.merge("Body weight", into: "Weight")
        catalog.merge("Weight", into: "Morning weight")
        XCTAssertEqual(catalog.resolve("body weight"), "Morning weight")
        catalog.merge("Morning weight", into: "Body weight")
        XCTAssertEqual(Set(["Weight", "Body weight", "Morning weight"].map(catalog.resolve)).count, 1)
    }

    func testThingsSaidTogetherOrInOtherUnitsAreNotSuggested() throws {
        let together = try database([[weight(70), weight(20, name: "Weight lifted")]])
        XCTAssertNil(MergeSuggestion.find(in: Stats.series(in: together), catalog: MeasureCatalog()))
        let units = try database([[weight(5, "km", name: "Run")], [weight(30, "min", name: "Run time")]])
        XCTAssertNil(MergeSuggestion.find(in: Stats.series(in: units), catalog: MeasureCatalog()))
    }

    func testAWordAloneNeedsNoReview() {
        let word = RecordDraft(category: .health, body: "Anxious", data: RecordData(measures: [Measure(name: "Mood", text: "anxious", kind: .label)]).json)
        XCTAssertFalse(CaptureService.needsReview([word]))
    }

    func testEditingAWordAndANumber() throws {
        let entry = try XCTUnwrap(try database([[Measure(name: "Headache", text: "mild", kind: .label), weight(70)]]).first)
        var edit = RecordEdit(entry)
        edit.values = ["strong", ""]
        XCTAssertEqual(RecordData.decode(edit.data)?.measures, [Measure(name: "Headache", text: "strong", kind: .label)])
    }
}
