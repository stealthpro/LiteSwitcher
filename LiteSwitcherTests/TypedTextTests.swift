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

    // MARK: - Characters a dropped key press left behind

    func testACaretThatMovedAllTheWayBackHasNoLeftovers() {
        // "вшыл" ended at 4: four deletes put the caret at 0.
        XCTAssertEqual(TypedText.leftovers(caret: 0, expected: 0, of: 4), 0)
    }

    func testACaretThatStoppedShortCountsTheCharactersStillThere() {
        XCTAssertEqual(TypedText.leftovers(caret: 1, expected: 0, of: 4), 1)
        XCTAssertEqual(TypedText.leftovers(caret: 3, expected: 1, of: 4), 2)
    }

    func testACaretThatDidNotMoveAtAllCountsTheWholeWord() {
        XCTAssertEqual(TypedText.leftovers(caret: 4, expected: 0, of: 4), 4)
    }

    func testALookBeforeTheDeletesWereHandledIsNotMistakenForLeftovers() {
        // The caret is still where it was when the word was read, but further back than expected means nothing is
        // left: no deletion may follow from it.
        XCTAssertEqual(TypedText.leftovers(caret: 2, expected: 3, of: 4), 0)
    }

    func testLeftoversAreNeverMoreThanTheWord() {
        XCTAssertEqual(TypedText.leftovers(caret: 9, expected: 0, of: 4), 4)
    }

    // MARK: - Leftovers the characters in front of the caret vouch for

    func testACaretThatStoppedShortWithTheWordsCharactersIsBelieved() {
        // "вшыл" lost three of its four characters: the first one is still there.
        XCTAssertEqual(TypedText.leftoverCount(of: "вшыл", in: "в", caret: 1, expected: 0), 1)
        // A dropped first press leaves the last character, which is the word's too.
        XCTAssertEqual(TypedText.leftoverCount(of: "asd", in: "d", caret: 1, expected: 0), 1)
    }

    /// The case a second machine showed in Slack: the field answered before it had handled the deletes, so the caret
    /// looked like it had stopped three characters short, in front of the space and the word before. Those characters
    /// are not the word's, and deleting them erases half of that word while nothing converts it.
    func testACaretReadLateDoesNotDeleteTheWordBefore() {
        XCTAssertEqual(TypedText.leftoverCount(of: "asd", in: "asd ", caret: 4, expected: 1), 0)
        XCTAssertEqual(TypedText.leftoverCount(of: "вшыл", in: "привет мир", caret: 10, expected: 6), 0)
    }

    func testCharactersThatAreNotTheWordsStopTheDeletion() {
        XCTAssertEqual(TypedText.leftoverCount(of: "disk", in: "привет ", caret: 7, expected: 3), 0)
        XCTAssertEqual(TypedText.leftoverCount(of: "asd", in: "qwe", caret: 3, expected: 0), 0)
    }

    func testNoLeftoversWhenTheCaretIsWhereItWasExpected() {
        XCTAssertEqual(TypedText.leftoverCount(of: "вшыл", in: "", caret: 0, expected: 0), 0)
        XCTAssertEqual(TypedText.leftoverCount(of: "asd", in: "asd ", caret: 4, expected: 4), 0)
    }

    /// A reading taken before the app handled the deletes shows the whole word, whose characters are its own: the
    /// count is right for that reading, which is why a press waits for the reading to stop changing before it deletes.
    func testAReadingFromBeforeTheDeletesCountsTheWholeWord() {
        XCTAssertEqual(TypedText.leftoverCount(of: "asd", in: "asd asd", caret: 7, expected: 4), 3)
    }
}
