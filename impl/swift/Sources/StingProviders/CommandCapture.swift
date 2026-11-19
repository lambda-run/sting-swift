import Foundation
import StingProtocol

/// Bounded one-shot reads shared by remote discovery and numeric collectors.
public enum CommandCapture {
    public struct Limits: Sendable {
        public let bytes: Int
        public let seconds: Int
        public init(bytes: Int, seconds: Int) {
            self.bytes = bytes
            self.seconds = seconds
        }
    }
    public struct Result: Sendable {
        public let output: Data
        public let status: Int32
    }
    private enum Failure {
        static let noExit = "Command ended without an exit status."
        static let noResponse = "Command ended without a response."
        static func tooLarge(_ limit: Int) -> String {
            "Command output exceeded \(limit.formatted()) bytes."
        }
        static func timedOut(_ seconds: Int) -> String {
            "Command did not respond within \(seconds) seconds."
        }
    }
    public static func read(
        provider: any CommandProvider, command: String, directory: String, limits: Limits
    ) async throws -> Result {
        try await withThrowingTaskGroup(of: Result.self) { group in
            group.addTask {
                var output = Data(), status: Int32?
                do {
                    for try await event in provider.execute(command: command, directory: directory)
                    {
                        try Task.checkCancellation()
                        switch event {
                        case .started: break
                        case .output(let bytes):
                            guard bytes.count <= limits.bytes - output.count else {
                                throw WorkspaceError.invalid(Failure.tooLarge(limits.bytes))
                            }
                            output.append(bytes)
                        case .exited(let value): status = value
                        }
                    }
                    await provider.waitForCancellation()
                } catch {
                    await provider.waitForCancellation()
                    throw error
                }
                guard let status else { throw WorkspaceError.invalid(Failure.noExit) }
                return Result(output: output, status: status)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(limits.seconds))
                throw WorkspaceError.invalid(Failure.timedOut(limits.seconds))
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else {
                throw WorkspaceError.invalid(Failure.noResponse)
            }
            return result
        }
    }
}

/// The actor serializes samples for one watch; process I/O remains asynchronous.
public actor NumericCollector {
    private static let limits = CommandCapture.Limits(bytes: 65_536, seconds: 10)
    private static let invalidReading = "Collector must print one finite number."
    private let provider: any CommandProvider
    public init(provider: any CommandProvider) { self.provider = provider }
    public func sample(script: String, directory: String) async throws -> Double {
        let text = try await output(script: script, directory: directory)
        guard let value = Double(text), value.isFinite else {
            throw WorkspaceError.invalid(Self.invalidReading)
        }
        return value
    }
    public func sampleText(script: String, directory: String) async throws -> String {
        let text = try await output(script: script, directory: directory)
        guard text.utf8.count <= ComputedColumn.maximumTextBytes, !text.contains("\0") else {
            throw WorkspaceError.invalid(
                "Collector text must be at most 4096 bytes without NUL characters.")
        }
        return text
    }
    private func output(script: String, directory: String) async throws -> String {
        let result = try await CommandCapture.read(
            provider: provider, command: script, directory: directory, limits: Self.limits)
        let text = String(decoding: result.output, as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard result.status == 0 else {
            throw WorkspaceError.invalid("Collector exited \(result.status): \(text)")
        }
        return text
    }
}
