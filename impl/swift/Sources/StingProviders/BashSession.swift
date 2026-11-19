import Foundation
import StingProtocol
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

public enum ShellEvent: Sendable {
    case started(String, String)
    case output(String?, Data)
    case completed(String, Int32, String)
    case ready(String)
    case exited(Int32, String?)
}

/// A real Bash or Zsh process owns cwd, exports and functions. Commands are serialized;
/// random framed records separate output from completion without parsing prompts.
/// The OS terminal wrapper supplies a controlling PTY. A single-line encoded
/// command channel keeps queued frames out of a running program's stdin.
public actor BashSession {
    private static let eventCapacity = 256
    private static let backpressureDelay: Duration = .milliseconds(5)
    public nonisolated let events: AsyncStream<ShellEvent>
    private let continuation: AsyncStream<ShellEvent>.Continuation
    private let configuration: ShellConfiguration
    private let marker = UUID().uuidString
    private var process: Process?
    private var termination: ProcessTermination?
    private var cleanup: Task<Void, Never>?
    private var input: AsyncPipeWriter?
    private var output: AsyncPipeReader?
    private var reader: Task<Void, Never>?
    private var pending: [(String, String)] = []
    private var active: String?
    private var buffer = Data()
    private var closed = false
    private var ready = false
    private var directory = "/"
    private var lastCommandStatus: Int32 = 0
    private var exitStatus: Int32?
    private var outputFinished = false
    private var terminalEmitted = false
    private var terminalPath: String?
    private var host: String?
    private var terminalSize = TerminalSize.initial
    private struct Completion {
        var data = Data()
        var continuation: CheckedContinuation<Data, Error>?
    }
    private var completions: [String: Completion] = [:]
    public init(configuration: ShellConfiguration = .cleanBash) {
        self.configuration = configuration
        (events, continuation) = AsyncStream.makeStream(
            bufferingPolicy: .bufferingOldest(Self.eventCapacity))
        continuation.onTermination = { @Sendable [weak self] _ in Task { await self?.close() } }
    }
    public func start(host: String?, directory: String) async throws {
        guard process == nil, !closed else {
            throw WorkspaceError.invalid("Shell has already started.")
        }
        let shellArguments = try host == nil ? configuration.arguments() : []
        let task = Process(), incoming = Pipe(), outgoing = Pipe()
        var environment = configuration.environment ?? ProcessInfo.processInfo.environment
        if !configuration.startupFiles {
            environment.removeValue(forKey: "BASH_ENV")
            environment.removeValue(forKey: "ENV")
        }
        task.environment = environment
        defer {
            try? incoming.fileHandleForReading.close()
            try? incoming.fileHandleForWriting.close()
            try? outgoing.fileHandleForReading.close()
            try? outgoing.fileHandleForWriting.close()
        }
        let writer = try AsyncPipeWriter(incoming.fileHandleForWriting)
        let output = try AsyncPipeReader(outgoing.fileHandleForReading)
        self.host = host
        let restoreDirectory =
            directory.hasPrefix("/")
            ? "builtin cd -- " + SSHCommandProvider.quote(directory) + " || exit\n" : ""
        let bootstrap =
            restoreDirectory
            + "export TERM=xterm-256color\nbuiltin trap ' : ' INT\n__sting_tty=$(/usr/bin/tty)\n/bin/stty -echo -onlcr -icanon min 1 time 0 rows \(terminalSize.rows) cols \(terminalSize.columns)\n"
            + record(id: "ready", status: "0")
            + "while IFS= read -r __sting_frame; do case \"$__sting_frame\" in "
            + marker
            + ":*) __sting_frame=${__sting_frame#*:}; builtin eval \"$(builtin printf '%b' \"$__sting_frame\")\";; esac; done"
        if let host {
            let remoteCommand =
                configuration.startupFiles
                ? "case \"${SHELL:-/bin/bash}\" in */bash|*/zsh) exec \"${SHELL:-/bin/bash}\" -l -i -c "
                    + SSHCommandProvider.quote(bootstrap)
                    + ";; *) printf '%s\\n' 'The integrated terminal supports Bash and Zsh.' >&2; exit 1;; esac"
                : "exec bash --noprofile --norc -c " + SSHCommandProvider.quote(bootstrap)
            task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            task.arguments =
                [
                    "-tt", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o",
                    "StrictHostKeyChecking=yes",
                ]
                + ((try? SSHCommandProvider.connectionOptions()) ?? [])
                + [
                    "--", host,
                    SSHCommandProvider.remoteScript(
                        command: remoteCommand, directory: directory),
                ]
        } else {
            task.executableURL = URL(fileURLWithPath: "/usr/bin/script")
            #if os(macOS)
                task.arguments =
                    [
                        "-q", "/dev/null", configuration.executable,
                    ] + shellArguments + [
                        "-c", bootstrap,
                    ]
            #else
                task.arguments = [
                    "-q", "-e", "-f", "-c",
                    ([configuration.executable] + shellArguments + ["-c", bootstrap])
                        .map(SSHCommandProvider.quote).joined(separator: " "),
                    "/dev/null",
                ]
            #endif
            task.currentDirectoryURL = URL(fileURLWithPath: directory)
        }
        task.standardInput = incoming
        task.standardOutput = outgoing
        task.standardError = outgoing
        task.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            Task { await self?.processDidExit(status) }
        }
        do { try task.run() } catch {
            writer.cancel()
            output.cancel()
            throw error
        }
        process = task
        input = writer
        self.output = output
        termination = ProcessTermination(pid: task.processIdentifier)
        reader = Task { [weak self] in
            do {
                while let data = try await output.read() {
                    try Task.checkCancellation()
                    await self?.consume(data)
                }
                await self?.outputDidEnd(nil)
            } catch {
                await self?.outputDidEnd(error)
            }
        }
    }
    /// TIOCSWINSZ updates the existing PTY and delivers SIGWINCH to its foreground group.
    public func resize(columns: Int, rows: Int) async throws {
        let size = TerminalSize(columns: columns, rows: rows)
        terminalSize = size
        guard let terminalPath, !closed else { return }
        if let host {
            // A second bounded SSH command changes the existing PTY, never the
            // running program's stdin. stty/ioctl delivers SIGWINCH remotely.
            let result = try await CommandCapture.read(
                provider: SSHCommandProvider(alias: host),
                command: "stty rows \(size.rows) cols \(size.columns) < "
                    + SSHCommandProvider.quote(terminalPath),
                directory: ".", limits: .init(bytes: 4096, seconds: 5))
            guard result.status == 0 else {
                throw WorkspaceError.invalid("Could not resize the remote terminal.")
            }
        } else {
            let descriptor = open(terminalPath, O_RDWR | O_NOCTTY)
            guard descriptor >= 0 else {
                throw WorkspaceError.invalid("Could not open the running terminal for resize.")
            }
            defer {
                #if canImport(Darwin)
                    _ = Darwin.close(descriptor)
                #elseif canImport(Glibc)
                    _ = Glibc.close(descriptor)
                #else
                    _ = Musl.close(descriptor)
                #endif
            }
            var size = winsize(
                ws_row: UInt16(size.rows), ws_col: UInt16(size.columns), ws_xpixel: 0, ws_ypixel: 0)
            guard ioctl(descriptor, TIOCSWINSZ, &size) == 0 else {
                throw WorkspaceError.invalid("Could not resize the running terminal.")
            }
        }
    }
    /// Input goes only to an executing program, never to the command parser.
    public func sendInput(_ text: String, commandID: String? = nil) async throws {
        if let commandID, commandID != active {
            throw WorkspaceError.invalid("That command is no longer accepting terminal input.")
        }
        guard active != nil, completions[active!] == nil, !closed else {
            throw WorkspaceError.invalid("No command is waiting for terminal input.")
        }
        guard text.utf8.count <= 65_536, !text.contains("\0") else {
            throw WorkspaceError.invalid("Terminal input exceeds 64 KiB or contains NUL.")
        }
        try await write(text)
    }
    public func enqueue(id: String, command: String) async throws {
        guard !closed else {
            throw WorkspaceError.invalid("Shell has ended. Open a new shell to continue.")
        }
        guard !id.isEmpty, id != "ready", id.utf8.count <= 256,
            id.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else {
            throw WorkspaceError.invalid("Invalid shell command identity.")
        }
        guard command.utf8.count <= 65_536, !command.contains("\0") else {
            throw WorkspaceError.invalid("Shell command exceeds 64 KiB or contains NUL.")
        }
        guard pending.count < 64 else {
            throw WorkspaceError.invalid("Shell queue is full. Wait for pending commands.")
        }
        pending.append((id, command))
        try await advance()
    }
    public func complete(_ query: ShellCompletion) async throws -> ShellCompletions {
        guard !closed, process != nil, active == nil, pending.isEmpty else {
            throw WorkspaceError.invalid(
                "Wait for the current command to finish before completing.")
        }
        let id = "completion-" + UUID().uuidString
        let timeout = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled {
                self.cancelCompletion(
                    id, error: WorkspaceError.invalid("Shell completion timed out."))
            }
        }
        defer { timeout.cancel() }
        let data = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                completions[id] = Completion(continuation: continuation)
                pending.append((id, query.script))
                Task {
                    do { try await self.advance() } catch {
                        self.cancelCompletion(id, error: error)
                    }
                }
            }
        } onCancel: {
            Task { await self.cancelCompletion(id, error: CancellationError()) }
        }
        return query.result(data)
    }
    private func cancelCompletion(_ id: String, error: Error) {
        completions[id]?.continuation?.resume(throwing: error)
        completions[id]?.continuation = nil
        if active != id {
            pending.removeAll { $0.0 == id }
            completions[id] = nil
        }
    }
    private func deliverOutput(_ data: Data) async {
        if let active, var completion = completions[active] {
            if data.count <= 262_144 - completion.data.count {
                completion.data.append(data)
                completions[active] = completion
            } else {
                cancelCompletion(
                    active,
                    error: WorkspaceError.invalid(
                        "Too many shell completions. Type more characters."))
            }
        } else {
            await emit(.output(active, data))
        }
    }
    private func advance() async throws {
        guard ready, active == nil, !pending.isEmpty, !closed else { return }
        let (id, command) = pending.removeFirst()
        active = id
        if completions[id] == nil { await emit(.started(id, directory)) }
        guard !closed else { throw CancellationError() }
        // Protocol printf records reset $?. Restore the previous command's
        // status before evaluating the next command, without changing shell state.
        // Completion code is already in eval's source, not waiting on stdin.
        // Large frames use noncanonical input; the program gets normal terminal input.
        let frame =
            "/bin/stty echo icanon\n(builtin exit \(lastCommandStatus))\nbuiltin eval "
            + SSHCommandProvider.quote(command)
            + "\n__sting_status=$?\n/bin/stty -echo -onlcr -icanon min 1 time 0\n"
            + record(id: id, status: "$__sting_status")
        let encoded = frame.utf8.map { String(format: "\\0%03o", $0) }.joined()
        // A program can finish before its final input reaches the PTY. Reject leftover
        // program text in the idle reader instead of evaluating it as another command.
        try await write("\n" + marker + ":" + encoded + "\n")
    }
    private func record(id: String, status: String) -> String {
        // IDs are data, never part of the shell's syntax or printf format.
        "builtin printf '\\036" + marker + "\\t%s\\t%s\\t%s\\t%s\\037' "
            + SSHCommandProvider.quote(id) + " \"" + status + "\" \"$__sting_tty\" \"$PWD\"\n"
    }
    private func write(_ text: String) async throws {
        guard let input, !closed else { throw AsyncPipeError.closed }
        try await input.write(Data(text.utf8))
    }
    private func consume(_ data: Data) async {
        buffer.append(data)
        let prefix = Data(([0x1e] + Array((marker + "\t").utf8)))
        while !buffer.isEmpty {
            guard let range = buffer.range(of: prefix) else {
                // Retain only a possible split prefix, not an unbounded line.
                var retained = 0
                for count in 1..<min(prefix.count, buffer.count + 1)
                where buffer.suffix(count).elementsEqual(prefix.prefix(count)) { retained = count }
                let count = buffer.count - retained
                if count > 0 {
                    await deliverOutput(Data(buffer.prefix(count)))
                    buffer = Data(buffer.dropFirst(count))
                }
                return
            }
            if range.lowerBound > buffer.startIndex {
                await deliverOutput(Data(buffer[..<range.lowerBound]))
                buffer = Data(buffer[range.lowerBound...])
            }
            guard let end = buffer.firstIndex(of: 0x1f) else { return }
            let fields = String(decoding: buffer[prefix.count..<end], as: UTF8.self).split(
                separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
            buffer = Data(buffer.dropFirst(end + 1))
            guard fields.count == 4, let status = Int32(fields[1]) else { continue }
            let id = String(fields[0]), directory = String(fields[3])
            if directory.hasPrefix("/") { self.directory = directory }
            if id == "ready" {
                let path = String(fields[2])
                guard path.hasPrefix("/dev/"),
                    !path.unicodeScalars.contains(where: {
                        CharacterSet.controlCharacters.contains($0)
                    })
                else { continue }
                terminalPath = path
                try? await resize(columns: terminalSize.columns, rows: terminalSize.rows)
                ready = true
                await emit(.ready(directory))
            } else if id == active {
                active = nil
                if let completion = completions.removeValue(forKey: id) {
                    completion.continuation?.resume(returning: completion.data)
                } else {
                    lastCommandStatus = status
                    await emit(.completed(id, status, directory))
                }
            }
            do { try await advance() } catch { await terminate(finishStream: false) }
        }
    }
    private func processDidExit(_ status: Int32) async {
        exitStatus = status
        await finishIfReady()
    }
    private func outputDidEnd(_ error: Error?) async {
        outputFinished = true
        output = nil
        if let error, !closed {
            await emit(.output(active, Data(error.localizedDescription.utf8)))
            await terminate(finishStream: false)
        }
        await finishIfReady()
    }
    private func finishIfReady() async {
        guard outputFinished, let status = exitStatus, !terminalEmitted else { return }
        terminalEmitted = true
        closed = true
        process = nil
        input?.cancel()
        input = nil
        pending.removeAll()
        if !buffer.isEmpty {
            await deliverOutput(buffer)
            buffer.removeAll()
        }
        let commandID = active.flatMap { completions[$0] == nil ? $0 : nil }
        for id in Array(completions.keys) {
            cancelCompletion(id, error: WorkspaceError.invalid("Shell ended during completion."))
        }
        completions.removeAll()
        await emit(.exited(status, commandID))
        continuation.finish()
    }
    private func emit(_ event: ShellEvent) async {
        while case .dropped = continuation.yield(event) {
            if Task.isCancelled { return }
            try? await Task.sleep(for: Self.backpressureDelay)
        }
    }
    public func close() async {
        await terminate(finishStream: true)
    }
    private func terminate(finishStream: Bool) async {
        if finishStream { continuation.finish() }
        if closed {
            if let cleanup { await cleanup.value }
            return
        }
        closed = true
        for id in Array(completions.keys) { cancelCompletion(id, error: CancellationError()) }
        completions.removeAll()
        pending.removeAll()
        input?.cancel()
        input = nil
        output?.cancel()
        reader?.cancel()
        // Explicit cancellation does not wait for a stalled event consumer to
        // make room for a terminal event. Normal EOF still drains before exit.
        if let termination {
            self.termination = nil
            let cleanup = Task { await termination.stop() }
            self.cleanup = cleanup
            await cleanup.value
        }
    }
}
