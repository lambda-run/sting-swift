import Foundation
import StingProtocol
import StingRuntime
import StingProviders

private actor ReplyWriter {
    private let output: AsyncPipeWriter
    private let encoder = WireCodec.encoder()

    init() throws {
        output = try AsyncPipeWriter(FileHandle.standardOutput)
    }

    func write(_ reply: WireReply) async throws {
        var payload = try encoder.encode(reply)
        payload.append(0x0A)
        try await output.write(payload)
    }
}

private enum CLIError: LocalizedError {
    case missingStorePath

    var errorDescription: String? {
        switch self {
        case .missingStorePath:
            return "Missing path after --store."
        }
    }
}

private func parseStoreURL(from arguments: [String]) throws -> URL? {
    guard let index = arguments.firstIndex(of: "--store") else {
        return nil
    }
    let valueIndex = index + 1
    guard arguments.indices.contains(valueIndex),
        !arguments[valueIndex].isEmpty,
        !arguments[valueIndex].hasPrefix("-")
    else {
        throw CLIError.missingStorePath
    }
    return URL(fileURLWithPath: arguments[valueIndex])
}

private func printUsage() {
    print(
        """
        Usage: stingd [--store PATH] [--no-monitor] [--model-provider openai|claude|morph --model MODEL]

        Connect your own account using OPENAI_API_KEY, ANTHROPIC_API_KEY or MORPH_API_KEY.
        Alternatives: PREFIX_API_KEY_FILE, PREFIX_ACCESS_TOKEN, PREFIX_ACCESS_TOKEN_FILE.
        Set exactly one credential source for the selected provider (PREFIX is OPENAI, ANTHROPIC or MORPH).
        --model can also be supplied as OPENAI_MODEL, ANTHROPIC_MODEL or MORPH_MODEL.
        Morph defaults to morph-kimik31; use --model morph-dsv41flash for faster responses.
        Access-token files are reread for each request; your token exchange process manages renewal.
        No credentials are saved. The selected provider ID is OpenAI, Claude or Morph in JSON commands.
        Without --model-provider, configure connections through the JSON protocol.
        """)
}

private func runDaemon(arguments: [String], environment: [String: String]) async throws {
    let storeURL = try parseStoreURL(from: arguments)
    let connection = try HeadlessModelConnection.load(
        arguments: arguments, environment: environment)
    let engine = try WorkspaceEngine(file: storeURL, shellConfiguration: .user)
    if let connection {
        await engine.configureModel(id: connection.id, provider: connection.provider())
    }
    StartupTrace.mark("daemon-workspace-ready")

    if !arguments.contains("--no-monitor") {
        await engine.startMonitoring()
    }

    do {
        let writer = try ReplyWriter()
        let input = try AsyncPipeReader(FileHandle.standardInput)
        defer { input.cancel() }

        let session = DaemonSession(engine: engine)
        let loop = DaemonRequestLoop(session: session)
        try await loop.run(
            lines: AsyncPipeLines(input),
            connectionFailed: { input.cancel() }
        ) { reply in
            try await writer.write(reply)
        }
    } catch {
        await engine.shutdown()
        throw error
    }
    await engine.shutdown()
}

StartupTrace.mark("daemon-entry")

let arguments = CommandLine.arguments
if arguments.contains("--help") {
    printUsage()
    exit(0)
}

do {
    try await runDaemon(arguments: arguments, environment: ProcessInfo.processInfo.environment)
} catch {
    FileHandle.standardError.write(Data("Sting: \(error.localizedDescription)\n".utf8))
    exit(1)
}
