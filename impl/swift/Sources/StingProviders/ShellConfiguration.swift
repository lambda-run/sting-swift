import Foundation
import StingProtocol
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// Clean Bash keeps headless callers deterministic. The app explicitly opts into the user's
/// login shell so startup files, PATH, aliases and functions match their terminal setup.
public struct ShellConfiguration: Sendable {
    public var executable: String
    public var startupFiles: Bool
    public var environment: [String: String]?
    public init(executable: String, startupFiles: Bool = true, environment: [String: String]? = nil)
    {
        self.executable = executable
        self.startupFiles = startupFiles
        self.environment = environment
    }
    public static let cleanBash = Self(executable: "/bin/bash", startupFiles: false)
    public static var user: Self {
        #if os(macOS)
            let fallback = "/bin/zsh"
        #else
            let fallback = "/bin/bash"
        #endif
        let environmentShell = ProcessInfo.processInfo.environment["SHELL"].flatMap {
            $0.isEmpty ? nil : $0
        }
        return Self(executable: environmentShell ?? accountShell() ?? fallback)
    }
    private static func accountShell() -> String? {
        var account = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16_384)
        return buffer.withUnsafeMutableBufferPointer { buffer in
            guard getpwuid_r(getuid(), &account, buffer.baseAddress!, buffer.count, &result) == 0,
                result != nil, let shell = account.pw_shell, shell.pointee != 0
            else { return nil }
            return String(cString: shell)
        }
    }
    public func arguments() throws -> [String] {
        guard executable.hasPrefix("/"), !executable.contains("\0") else {
            throw WorkspaceError.invalid("The shell must be an absolute executable path.")
        }
        switch URL(fileURLWithPath: executable).lastPathComponent {
        case "bash": return startupFiles ? ["-l", "-i"] : ["--noprofile", "--norc"]
        case "zsh": return startupFiles ? ["-l", "-i"] : ["-f"]
        default:
            throw WorkspaceError.invalid(
                "The integrated terminal supports Bash and Zsh. Your configured shell is \(executable)."
            )
        }
    }
}
