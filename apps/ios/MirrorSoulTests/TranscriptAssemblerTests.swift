import XCTest
@testable import MirrorSoul

final class TranscriptAssemblerTests: XCTestCase {
    private func said(_ parts: [String], start: String = "") -> String {
        var assembler = TranscriptAssembler(startingWith: start)
        parts.forEach { assembler.update($0) }
        return assembler.text
    }

    func testWordsAfterAPauseAreAddedNotReplaced() {
        XCTAssertEqual(said(["Lunch", "Lunch was", "Lunch was 35 on my Visa", "And", "And coffee", "And coffee was 5"]),
                       "Lunch was 35 on my Visa And coffee was 5")
        XCTAssertEqual(said(["I went to the shop", "I", "I bought bread"]), "I went to the shop I bought bread")
    }

    func testCorrectionsWhileSpeakingReplace() {
        XCTAssertEqual(said(["Launch", "Lunch", "Lunch was thirty", "Lunch was 35"]), "Lunch was 35")
        XCTAssertEqual(said(["Lunch was 35 on my visor", "Lunch was 35 on my Visa"]), "Lunch was 35 on my Visa")
        XCTAssertEqual(said(["Lunch was 35", ""]), "Lunch was 35")
    }

    func testAStretchTheRecognizerClosedIsNotDoubled() {
        var assembler = TranscriptAssembler()
        assembler.update("Lunch was 35", endsStretch: true)
        assembler.update("Lunch was 35 on my Visa")
        XCTAssertEqual(assembler.text, "Lunch was 35 on my Visa")
        assembler.update("Lunch was 35 on my Visa", endsStretch: true)
        assembler.update("Coffee")
        XCTAssertEqual(assembler.text, "Lunch was 35 on my Visa Coffee")
    }

    func testPausingAndTypedWordsAreKept() {
        var assembler = TranscriptAssembler(startingWith: "Typed first.")
        assembler.update("Then spoken")
        assembler.close()
        assembler.update("Then spoken again")
        XCTAssertEqual(assembler.text, "Typed first. Then spoken Then spoken again")
    }

    func testLanguagesWithoutSpaces() {
        XCTAssertEqual(said(["今日", "今日はとても疲れた", "明日", "明日は休む"]), "今日はとても疲れた 明日は休む")
    }
}
