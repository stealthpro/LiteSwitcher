import XCTest

final class AppInstanceLockTests: XCTestCase {
    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LiteSwitcherLock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testASecondCopyCannotTakeTheSameLock() throws {
        let directory = try makeDirectory()
        var first: AppInstanceLock?
        switch AppInstanceLock.acquire(in: directory) {
        case .acquired(let lock):
            first = lock
        case .heldByAnotherInstance, .failed:
            return XCTFail("the first copy should get the lock")
        }

        switch AppInstanceLock.acquire(in: directory) {
        case .heldByAnotherInstance:
            break
        case .acquired, .failed:
            XCTFail("a second copy must not get the lock while the first has it")
        }

        first = nil
        switch AppInstanceLock.acquire(in: directory) {
        case .acquired:
            break
        case .heldByAnotherInstance, .failed:
            XCTFail("the lock must be released when its owner goes away")
        }
    }

    func testALocationThatIsNotADirectoryFailsInsteadOfLookingLikeAnotherCopy() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("LiteSwitcherLock-\(UUID().uuidString)")
        try Data("not a directory".utf8).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }

        switch AppInstanceLock.acquire(in: file) {
        case .failed:
            break
        case .acquired, .heldByAnotherInstance:
            XCTFail("an unwritable location should be reported as a failure")
        }
    }

    func testTheAppHasADirectoryForItsLock() {
        XCTAssertNotNil(AppInstanceLock.defaultDirectory())
    }
}
