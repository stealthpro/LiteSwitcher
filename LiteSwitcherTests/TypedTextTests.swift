import XCTest

final class TypedTextTests: XCTestCase {
    // MARK: - The word a press converts

    func testTheLastWordIsTaken() {
        XCTAssertEqual(TypedText.word(in: "ghbdtn"), "ghbdtn")
        XCTAssertEqual(TypedText.word(in: "привет мир"), "мир")
    }

    func testTheSpacesAfterTheWordAreKept() {
        XCTAssertEqual(TypedText.word(in: "ghbdtn "), "ghbdtn ")
        XCTAssertEqual(TypedText.word(in: "ghbdtn   "), "ghbdtn   ")
        XCTAssertEqual(TypedText.word(in: "привет мир "), "мир ")
    }

    func testTextWithoutAWordHasNoWord() {
        XCTAssertEqual(TypedText.word(in: ""), "")
        XCTAssertEqual(TypedText.word(in: "   "), "")
        XCTAssertEqual(TypedText.word(in: "\n\t"), "")
    }

    // MARK: - Reconciling the buffer with the field

    func testAFieldThatAgreesLeavesTheBufferAlone() {
        XCTAssertEqual(TypedText.reconcile(buffer: "вшыл", onScreen: "вшыл"), "вшыл")
    }

    /// The tap missed the first key, so the buffer starts one character late. Converting the buffer would delete one
    /// character too few and leave that first letter in the other layout.
    func testTheFieldWinsWhenTheBufferStartsLate() {
        XCTAssertEqual(TypedText.reconcile(buffer: "шыл", onScreen: "вшыл"), "вшыл")
        XCTAssertEqual(TypedText.reconcile(buffer: "ыл", onScreen: "вшыл"), "вшыл")
    }

    /// The app dropped a key it never inserted, so the buffer starts one character early. Converting the buffer would
    /// type a converted character in front of the word.
    func testTheFieldWinsWhenTheBufferStartsEarly() {
        XCTAssertEqual(TypedText.reconcile(buffer: "ившыл", onScreen: "вшыл"), "вшыл")
        XCTAssertEqual(TypedText.reconcile(buffer: "ghbвшыл", onScreen: "вшыл"), "вшыл")
    }

    func testTheFieldWinsWithTheSpacesAfterTheWord() {
        XCTAssertEqual(TypedText.reconcile(buffer: "шыл ", onScreen: "вшыл "), "вшыл ")
    }

    /// The field has the trailing space, the buffer does not: the letters agree, and the buffer's count is the one that
    /// matches the field, because a space typed last may still be in flight when the field is asked.
    func testATrailingSpaceIsNotADifference() {
        XCTAssertEqual(TypedText.reconcile(buffer: "вшыл ", onScreen: "вшыл"), "вшыл ")
        XCTAssertEqual(TypedText.reconcile(buffer: "вшыл", onScreen: "вшыл "), "вшыл")
    }

    /// The field is showing other text — a different control, or the app in front of the one typed in. Its word must
    /// not be converted over the user's.
    func testTheBufferStaysWhenTheFieldShowsOtherText() {
        XCTAssertEqual(TypedText.reconcile(buffer: "вшыл", onScreen: "hello"), "вшыл")
        XCTAssertEqual(TypedText.reconcile(buffer: "disk", onScreen: "diskette"), "disk")
    }

    func testNoAnswerFromTheFieldLeavesTheBuffer() {
        XCTAssertEqual(TypedText.reconcile(buffer: "вшыл", onScreen: nil), "вшыл")
        XCTAssertEqual(TypedText.reconcile(buffer: "вшыл", onScreen: ""), "вшыл")
    }

    func testAnEmptyBufferStaysEmpty() {
        XCTAssertEqual(TypedText.reconcile(buffer: "", onScreen: "вшыл"), "")
        XCTAssertEqual(TypedText.reconcile(buffer: "", onScreen: nil), "")
    }
}
