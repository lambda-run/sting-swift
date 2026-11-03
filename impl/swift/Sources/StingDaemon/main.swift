import Foundation
import StingProtocol
import StingRuntime

let arguments=CommandLine.arguments
let file:URL?=arguments.firstIndex(of:"--store").flatMap { i in arguments.indices.contains(i+1) ? URL(fileURLWithPath:arguments[i+1]):nil }
do {
    let engine=try WorkspaceEngine(file:file)
    let session=DaemonSession(engine:engine)
    if !arguments.contains("--no-monitor") { await engine.startMonitoring() }
    while let line=readLine() {
        let reply:WireReply
        do { reply=await session.handle(try WireCodec.decoder().decode(WireRequest.self,from:Data(line.utf8))) }
        catch { reply=WireReply(id:"unknown",error:error.localizedDescription) }
        FileHandle.standardOutput.write(try WireCodec.encoder().encode(reply)+Data([10]))
    }
    await engine.shutdown()
} catch {
    FileHandle.standardError.write(Data("Sting: \(error.localizedDescription)\n".utf8)); exit(1)
}
