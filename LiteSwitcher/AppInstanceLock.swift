import Darwin
import Foundation

/// Keeps a second copy of LiteSwitcher from running at the same time.
///
/// Two copies would each install an event tap and act on the same key press. One conversion would delete and type
/// the word while the other is still reading it, and the layouts they select would fight over the next keystrokes.
/// The lock is held by the kernel until the process exits, so a crash never leaves a stale lock behind.
final class AppInstanceLock {
    enum Result {
        case acquired(AppInstanceLock)
        case heldByAnotherInstance
        case failed
    }

    private let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        close(descriptor)
    }

    /// The directory the app keeps its own files in.
    static func defaultDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LiteSwitcher", isDirectory: true)
    }

    /// Takes the lock in `directory`. A directory that cannot be created or opened is reported as `.failed` rather
    /// than `.heldByAnotherInstance`, so a permissions problem does not stop the app from starting at all.
    static func acquire(in directory: URL) -> Result {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return .failed
        }
        let path = directory.appendingPathComponent("instance.lock").path
        let descriptor = open(path, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { return .failed }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let error = errno
            close(descriptor)
            return error == EWOULDBLOCK ? .heldByAnotherInstance : .failed
        }
        return .acquired(AppInstanceLock(descriptor: descriptor))
    }
}
