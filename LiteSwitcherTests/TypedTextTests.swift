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

    /// A space typed last may still be in flight when the field is asked, so the buffer's space is kept.
    func testATrailingSpaceInTheBufferIsKept() {
        XCTAssertEqual(TypedText.reconcile(buffer: "вшыл ", onScreen: "вшыл"), "вшыл ")
        XCTAssertEqual(TypedText.reconcile(buffer: "вшыл   ", onScreen: "вшыл "), "вшыл   ")
    }

    /// Conversely, a field that is ahead by a space has seen a key the tap missed.
    func testATrailingSpaceTheFieldSeesWins() {
        XCTAssertEqual(TypedText.reconcile(buffer: "вшыл", onScreen: "вшыл "), "вшыл ")
        XCTAssertEqual(TypedText.reconcile(buffer: "вшыл ", onScreen: "вшыл   "), "вшыл   ")
    }

    /// The field is showing other text — a different control, or the app in front of the one typed in. Its word must
    /// not be converted over the user's.
    func testTheBufferStaysWhenTheFieldShowsOtherText() {
        XCTAssertEqual(TypedText.reconcile(buffer: "вшыл", onScreen: "hello"), "вшыл")
        XCTAssertEqual(TypedText.reconcile(buffer: "disk", onScreen: "dusk"), "disk")
        XCTAssertEqual(TypedText.reconcile(buffer: "disk", onScreen: "diskette"), "disk")
    }

    /// A field with more characters than the buffer cannot be behind it: the extra characters are a key the tap
    /// missed, and using the buffer would delete only part of the word on screen.
    func testTheFieldWinsWhenItHasExtraTrailingCharacters() {
        XCTAssertEqual(TypedText.reconcile(buffer: "вшы", onScreen: "вшыл"), "вшыл")
        XCTAssertEqual(TypedText.reconcile(buffer: "dis", onScreen: "disk"), "disk")
    }

    /// A difference larger than a key press or two is another word, not the tap missing the end of this one.
    func testADifferenceTooLargeToBeAMissedKeyIsIgnored() {
        XCTAssertEqual(TypedText.reconcile(buffer: "disk", onScreen: "diskette"), "disk")
        XCTAssertEqual(TypedText.reconcile(buffer: "abc", onScreen: "b"), "abc")
    }

    /// Characters missing in the middle of the word are a dropped key, not a field that is behind: a lagging read
    /// only misses the end.
    func testTheFieldWinsWhenACharacterInTheMiddleIsMissing() {
        XCTAssertEqual(TypedText.reconcile(buffer: "asdf", onScreen: "adf"), "adf")
        XCTAssertEqual(TypedText.reconcile(buffer: "adf", onScreen: "asdf"), "asdf")
        XCTAssertEqual(TypedText.reconcile(buffer: "ghbdtn", onScreen: "ghbtn"), "ghbtn")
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
        // Deletes are taken from the end, so what a dropped delete leaves is always a prefix of the word.
        XCTAssertEqual(TypedText.leftoverCount(of: "asd", in: "a", caret: 1, expected: 0), 1)
        XCTAssertEqual(TypedText.leftoverCount(of: "asd", in: "as", caret: 2, expected: 0), 2)
    }

    /// A character that the word contains but that is not in front of the caret's prefix is not what the deletes
    /// left behind.
    func testALetterFromLaterInTheWordIsNotALeftover() {
        XCTAssertEqual(TypedText.leftoverCount(of: "asd", in: "d", caret: 1, expected: 0), 0)
        XCTAssertEqual(TypedText.leftoverCount(of: "asd", in: "s", caret: 1, expected: 0), 0)
    }

    /// Carets are reported in UTF-16 units while a Delete removes one character; an emoji is two units and one
    /// character. The count returned is the number of characters to delete.
    func testEmojiCountAsOneCharacterAndTwoUTF16Units() {
        XCTAssertEqual(TypedText.leftoverCount(of: "🙂a", in: "🙂a", caret: 3, expected: 0), 2)
        XCTAssertEqual(TypedText.leftoverCount(of: "🙂a", in: "🙂", caret: 2, expected: 0), 1)
        XCTAssertEqual(TypedText.leftovers(caret: 4, expected: 1, of: "🙂a".utf16.count), 3)
    }

    /// A caret placed in the middle of a surrogate pair cannot be acted on.
    func testACaretInsideASurrogatePairIsIgnored() {
        XCTAssertEqual(TypedText.leftoverCount(of: "🙂", in: "🙂", caret: 1, expected: 0), 0)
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

    // MARK: - Deciding what a look at the field means

    private func field(_ word: String, _ caret: Int, _ before: String) -> TypedTextReader.FieldWord {
        TypedTextReader.FieldWord(word: word, caret: caret, before: before)
    }

    func testAReadingThatHasNotChangedDoesNotJustifyMoreDeletes() {
        let initial = field("asd", 7, "asd asd")
        XCTAssertEqual(
            DeletionCheck.step(reading: initial, initial: initial, last: nil, word: "asd", expected: 4, repairs: 0),
            .wait
        )
    }

    func testAStableReadingOfWhatTheDeletesLeftIsDeleted() {
        let initial = field("asd", 7, "asd asd")
        let progress = field("as", 6, "asd as")
        XCTAssertEqual(
            DeletionCheck.step(reading: progress, initial: initial, last: nil, word: "asd", expected: 4, repairs: 0),
            .wait,
            "the first look only establishes a baseline"
        )
        XCTAssertEqual(
            DeletionCheck.step(reading: progress, initial: initial, last: progress, word: "asd", expected: 4, repairs: 0),
            .delete(2)
        )
    }

    func testTheNumberOfRepairsIsBounded() {
        let initial = field("asd", 7, "asd asd")
        let progress = field("as", 6, "asd as")
        XCTAssertEqual(
            DeletionCheck.step(reading: progress, initial: initial, last: progress, word: "asd", expected: 4, repairs: 2),
            .done
        )
    }

    func testNoLeftoversAndNoAnswerEndTheCheck() {
        let initial = field("asd", 7, "asd asd")
        let clean = field("", 4, "asd ")
        XCTAssertEqual(
            DeletionCheck.step(reading: clean, initial: initial, last: nil, word: "asd", expected: 4, repairs: 0),
            .done
        )
        XCTAssertEqual(
            DeletionCheck.step(reading: nil, initial: initial, last: nil, word: "asd", expected: 4, repairs: 0),
            .done
        )
    }
}
