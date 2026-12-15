import Darwin
import Foundation

/// Git and other clients observe index.lock while Lookout works on a private copy.
final class ReviewedIndex {
    let path: String
    private let index: String
    private let lock: String
    private let lockFD: Int32
    private let temporaryDirectory: URL
    private var preserveCopy = false

    init(directory: String) throws {
        let index = directory + "/index"
        let lock = index + ".lock"
        let fd = open(lock, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw WorkingTreeProblem("Git’s index is locked or unavailable.") }
        let temporaryDirectory = URL(fileURLWithPath: directory, isDirectory: true)
            .appendingPathComponent("lookout-index-" + UUID().uuidString, isDirectory: true)
        let path = temporaryDirectory.appendingPathComponent("index").path
        do {
            try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            var info = stat()
            if lstat(index, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFREG else {
                    throw WorkingTreeProblem("The Git index must be a regular file.")
                }
                try FileManager.default.copyItem(atPath: index, toPath: path)
            } else if errno != ENOENT {
                throw WorkingTreeProblem("Could not read the Git index.")
            }
        } catch {
            close(fd)
            unlink(lock)
            try? FileManager.default.removeItem(at: temporaryDirectory)
            throw error
        }
        self.index = index
        self.lock = lock
        self.lockFD = fd
        self.temporaryDirectory = temporaryDirectory
        self.path = path
    }

    deinit {
        if ownsLock { unlink(lock) }
        close(lockFD)
        if !preserveCopy { try? FileManager.default.removeItem(at: temporaryDirectory) }
    }

    private var ownsLock: Bool {
        var original = stat()
        var current = stat()
        return fstat(lockFD, &original) == 0 && lstat(lock, &current) == 0 &&
            original.st_dev == current.st_dev && original.st_ino == current.st_ino
    }

    func install() throws {
        let file = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if file < 0, errno == ENOENT, !FileManager.default.fileExists(atPath: index) { return }
        let copyIsReady = file >= 0 && fsync(file) == 0
        if file >= 0 { close(file) }
        guard copyIsReady, ownsLock, rename(path, index) == 0 else {
            preserveCopy = true
            throw WorkingTreeProblem("Could not reconcile Git’s index. Lookout retained the reviewed index copy in the Git directory. Check the branch and index before retrying.")
        }
    }

    func retainForRecovery() { preserveCopy = true }
}
