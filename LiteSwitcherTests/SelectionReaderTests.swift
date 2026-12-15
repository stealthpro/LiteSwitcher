import AppKit
import ApplicationServices
import XCTest

@MainActor
final class SelectionReaderTests: XCTestCase {
    // MARK: - Reading the text of a range

    func testRangeIsCutInUTF16Units() {
        XCTAssertEqual(SelectionReader.substring(of: "привет", in: CFRange(location: 0, length: 6)), "привет")
        XCTAssertEqual(SelectionReader.substring(of: "привет", in: CFRange(location: 2, length: 2)), "ив")
        XCTAssertEqual(SelectionReader.substring(of: "hello world", in: CFRange(location: 6, length: 5)), "world")
    }

    func testAWholeTextSelectionReturnsTheWholeText() {
        let text = "ghbdtn руддщ"
        XCTAssertEqual(SelectionReader.substring(of: text, in: CFRange(location: 0, length: text.utf16.count)), text)
    }

    func testEmptyAndNegativeRangesReturnNothing() {
        XCTAssertNil(SelectionReader.substring(of: "abc", in: CFRange(location: 0, length: 0)))
        XCTAssertNil(SelectionReader.substring(of: "abc", in: CFRange(location: -1, length: 2)))
        XCTAssertNil(SelectionReader.substring(of: "abc", in: CFRange(location: 2, length: -2)))
    }

    func testARangePastTheEndReturnsNothing() {
        XCTAssertNil(SelectionReader.substring(of: "abc", in: CFRange(location: 2, length: 2)))
        XCTAssertNil(SelectionReader.substring(of: "abc", in: CFRange(location: 10, length: 1)))
    }

    func testARangeThatWouldSplitASurrogatePairReturnsNothing() {
        XCTAssertNil(SelectionReader.substring(of: "😀a", in: CFRange(location: 0, length: 1)), "half an emoji is not text")
        XCTAssertNil(SelectionReader.substring(of: "😀a", in: CFRange(location: 1, length: 1)), "a lone low surrogate is not text")
    }

    func testTextAfterAnEmojiIsStillCutCorrectly() {
        XCTAssertEqual(SelectionReader.substring(of: "😀a", in: CFRange(location: 2, length: 1)), "a")
        XCTAssertEqual(SelectionReader.substring(of: "a😀b", in: CFRange(location: 3, length: 1)), "b")
    }

    // MARK: - Reading the selection with ⌘C

    /// Holds the pasteboard state the probe reads, so a test can make the app answer, or not.
    private final class Pasteboard {
        var changeCount = 10
        var copies = 0
        var restored: [Int] = []
    }

    private func probe(
        _ pasteboard: Pasteboard,
        string: String?,
        attempts: Int = 3,
        writes: Bool = true
    ) -> ClipboardSelection.Probe<Int> {
        ClipboardSelection.Probe(
            copy: {
                pasteboard.copies += 1
                if writes { pasteboard.changeCount += 1 }
            },
            changeCount: { pasteboard.changeCount },
            string: { string },
            save: { 7 },
            restore: { pasteboard.restored.append($0) },
            wait: {},
            attempts: attempts
        )
    }

    func testTheCopiedTextIsReturnedAndTheClipboardIsPutBack() {
        let pasteboard = Pasteboard()
        let result = ClipboardSelection.read(probe(pasteboard, string: "ghbdtn"))
        XCTAssertEqual(result, "ghbdtn")
        XCTAssertEqual(pasteboard.copies, 1)
        XCTAssertEqual(pasteboard.restored, [7], "the user's clipboard must come back")
    }

    func testAnAppThatCopiesNothingLeavesTheClipboardAlone() {
        let pasteboard = Pasteboard()
        let result = ClipboardSelection.read(probe(pasteboard, string: "stale", writes: false))
        XCTAssertNil(result)
        XCTAssertEqual(pasteboard.copies, 1)
        XCTAssertTrue(pasteboard.restored.isEmpty, "an unchanged clipboard must not be rewritten")
    }

    func testTheOutcomeReportsACopyThatNeverChangedTheClipboard() {
        let pasteboard = Pasteboard()
        let outcome = ClipboardSelection.outcome(probe(pasteboard, string: "stale", writes: false))
        XCTAssertNil(outcome.text)
        XCTAssertFalse(outcome.changed)
        XCTAssertEqual(outcome.polls, 3)
        XCTAssertTrue(pasteboard.restored.isEmpty)
    }

    func testANonTextCopyIsPutBackToo() {
        let pasteboard = Pasteboard()
        let result = ClipboardSelection.read(probe(pasteboard, string: nil))
        XCTAssertNil(result, "a copied file has no string to convert")
        XCTAssertEqual(pasteboard.restored, [7])
    }

    func testAnEmptyCopyCountsAsNoSelection() {
        let pasteboard = Pasteboard()
        let result = ClipboardSelection.read(probe(pasteboard, string: ""))
        XCTAssertNil(result)
        XCTAssertEqual(pasteboard.restored, [7])
    }

    func testTheWaitIsBounded() {
        let pasteboard = Pasteboard()
        var waited = 0
        var probe = probe(pasteboard, string: nil, attempts: 4, writes: false)
        probe.wait = { waited += 1 }
        XCTAssertNil(ClipboardSelection.read(probe))
        XCTAssertEqual(waited, 4, "the app is polled a fixed number of times, never forever")
    }

    // MARK: - Putting the clipboard back

    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("LiteSwitcherTests.\(UUID().uuidString)"))
    }

    func testTheSnapshotCanBeWrittenBack() {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("old", forType: .string))

        let snapshot = ClipboardSelection.snapshot(of: pasteboard)
        XCTAssertEqual(snapshot.items.count, 1)

        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("new", forType: .string))
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects(snapshot.items), "a snapshot has to be writable, unlike the items it copies")
        XCTAssertEqual(pasteboard.string(forType: .string), "old")
    }

    func testTheSnapshotKeepsEveryTypeOfAnItem() {
        let pasteboard = makePasteboard()
        let item = NSPasteboardItem()
        item.setString("old text", forType: .string)
        item.setData(Data("rtf".utf8), forType: .rtf)
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([item]))

        let snapshot = ClipboardSelection.snapshot(of: pasteboard)
        XCTAssertEqual(Set(snapshot.items.first?.types ?? []), [.string, .rtf])

        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects(snapshot.items))
        XCTAssertEqual(pasteboard.string(forType: .string), "old text")
        XCTAssertEqual(pasteboard.data(forType: .rtf), Data("rtf".utf8))
    }

    func testAnEmptyClipboardIsRememberedAsEmpty() {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()

        let snapshot = ClipboardSelection.snapshot(of: pasteboard)

        XCTAssertTrue(snapshot.items.isEmpty)
        XCTAssertFalse(snapshot.hadItems)
    }

    func testALateAnswerIsStillRead() {
        let pasteboard = Pasteboard()
        var waited = 0
        var probe = probe(pasteboard, string: "поздно", attempts: 4, writes: false)
        probe.wait = {
            waited += 1
            if waited == 2 { pasteboard.changeCount += 1 }
        }
        XCTAssertEqual(ClipboardSelection.read(probe), "поздно")
        XCTAssertEqual(pasteboard.restored, [7])
    }
}
