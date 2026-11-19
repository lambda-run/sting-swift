import Foundation
import StingProtocol

/// Parse only. Command lookup and runtime success cannot be established without execution.
public enum ShellSyntax {
    public static func validate(
        _ command: String, configuration: ShellConfiguration = .user
    ) async throws {
        guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkspaceError.invalid("Enter a command.")
        }
        _ = try configuration.arguments()
        let shell = URL(fileURLWithPath: configuration.executable).lastPathComponent
        let options = shell == "bash" ? "--noprofile --norc -n -c" : "-f -n -c"
        let invocation =
            "\(SSHCommandProvider.quote(configuration.executable)) \(options) \(SSHCommandProvider.quote(command))"
        let result = try await CommandCapture.read(
            provider: LocalProcessProvider(), command: invocation,
            directory: FileManager.default.temporaryDirectory.path,
            limits: .init(bytes: 65_536, seconds: 3))
        guard result.status == 0 else {
            let detail = String(decoding: result.output, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw WorkspaceError.invalid("Shell syntax error: \(detail)")
        }
    }
}
