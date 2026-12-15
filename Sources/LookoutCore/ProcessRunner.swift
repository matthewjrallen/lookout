import Darwin
import Foundation
import os

struct CommandResult: Sendable {
    let code: Int32
    let output: Data
    let error: Data
    let expired: Bool
    var truncated = false
}

enum ProcessRunner {
    static func run(
        _ executable: String, _ arguments: [String], environment: [String: String], timeout: TimeInterval,
        literalPaths: [Data] = [], outputLimit: Int = 64 * 1024 * 1024,
        consumeOutput: (@Sendable (ArraySlice<UInt8>) -> Void)? = nil, input: Data? = nil
    ) async -> CommandResult {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: execute(
                        executable, arguments, environment, timeout, cancelled, literalPaths, outputLimit, consumeOutput, input
                    ))
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private static func execute(
        _ executable: String, _ arguments: [String], _ environment: [String: String], _ timeout: TimeInterval,
        _ cancelled: OSAllocatedUnfairLock<Bool>, _ literalPaths: [Data], _ outputLimit: Int,
        _ consumeOutput: (@Sendable (ArraySlice<UInt8>) -> Void)?, _ input: Data?
    ) -> CommandResult {
        let failure = CommandResult(code: -1, output: Data(), error: Data(), expired: false)
        guard !cancelled.withLock({ $0 }) else { return failure }
        let output = Pipe()
        let error = Pipe()
        let outputFD = output.fileHandleForReading.fileDescriptor
        let errorFD = error.fileHandleForReading.fileDescriptor
        let outputWriter = output.fileHandleForWriting.fileDescriptor
        let errorWriter = error.fileHandleForWriting.fileDescriptor
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return failure }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { return failure }
        defer { posix_spawnattr_destroy(&attributes) }

        var inputFile: UnsafeMutablePointer<FILE>?
        defer { if let inputFile { fclose(inputFile) } }
        if let input {
            guard let file = tmpfile() else { return failure }
            inputFile = file
            let written = input.withUnsafeBytes { fwrite($0.baseAddress, 1, $0.count, file) }
            guard written == input.count, fflush(file) == 0, fseek(file, 0, SEEK_SET) == 0,
                  posix_spawn_file_actions_adddup2(&actions, fileno(file), STDIN_FILENO) == 0 else { return failure }
        } else {
            guard posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0
            else { return failure }
        }
        guard
              posix_spawn_file_actions_adddup2(&actions, outputWriter, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, errorWriter, STDERR_FILENO) == 0,
              posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawnattr_setpgroup(&attributes, 0) == 0,
              fcntl(outputFD, F_SETFL, O_NONBLOCK) != -1,
              fcntl(errorFD, F_SETFL, O_NONBLOCK) != -1
        else { return failure }

        let argv = ([executable] + arguments).map { strdup($0) } + literalPaths.map { path in
            (Array(path) + [0]).withUnsafeBytes { strdup($0.baseAddress!.assumingMemoryBound(to: CChar.self)) }
        }
        let envp = environment.map { strdup("\($0.key)=\($0.value)") }
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, executable, &actions, &attributes, argv + [nil], envp + [nil]) == 0 else {
            return failure
        }
        output.fileHandleForWriting.closeFile()
        error.fileHandleForWriting.closeFile()

        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var descriptors = [
            pollfd(fd: outputFD, events: Int16(POLLIN), revents: 0),
            pollfd(fd: errorFD, events: Int16(POLLIN), revents: 0)
        ]
        var buffers = [Data(), Data()]
        var scratch = [UInt8](repeating: 0, count: 32_768)
        var status: Int32 = 0
        var childExited = false

        while !(childExited && descriptors.allSatisfy({ $0.fd < 0 })) {
            let expired = ProcessInfo.processInfo.systemUptime >= deadline
            if expired || cancelled.withLock({ $0 }) {
                kill(-pid, SIGKILL)
                if !childExited {
                    while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
                }
                return CommandResult(code: -1, output: Data(), error: Data(), expired: expired)
            }

            let wait: Int32 = descriptors.allSatisfy { $0.fd < 0 } ? 5 : 50
            _ = poll(&descriptors, nfds_t(descriptors.count), wait)
            for index in descriptors.indices where descriptors[index].revents != 0 {
                let count = read(descriptors[index].fd, &scratch, scratch.count)
                if count > 0 {
                    if index == 0, let consumeOutput {
                        consumeOutput(scratch.prefix(count))
                        continue
                    }
                    let limit = index == 0 ? outputLimit : 128 * 1024
                    if buffers[index].count + count <= limit {
                        buffers[index].append(contentsOf: scratch.prefix(count))
                    } else if index == 0 {
                        buffers[index].append(contentsOf: scratch.prefix(limit - buffers[index].count))
                        kill(-pid, SIGKILL)
                        if !childExited {
                            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
                        }
                        return CommandResult(code: -1, output: buffers[0], error: Data(), expired: false, truncated: true)
                    }
                } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
                    descriptors[index].fd = -1
                }
            }
            if !childExited {
                childExited = waitpid(pid, &status, WNOHANG) == pid
            }
        }

        let code: Int32 = status & 0x7f == 0 ? (status >> 8) & 0xff : -1
        return CommandResult(code: code, output: buffers[0], error: buffers[1], expired: false)
    }
}

actor GitProcessSlots {
    private var available = 2
    private var waiters: [(UUID, CheckedContinuation<Void, Error>)] = []

    func acquire() async throws {
        try Task.checkCancellation()
        if available > 0 {
            available -= 1
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters.append((id, continuation))
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    func release() {
        if waiters.isEmpty { available += 1 }
        else { waiters.removeFirst().1.resume() }
    }

    private func cancel(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.0 == id }) else { return }
        waiters.remove(at: index).1.resume(throwing: CancellationError())
    }
}
