import Testing
import Foundation
import StingProtocol
import StingRuntime
@testable import StingProviders

struct DaemonTests {
    @Test func wireSupportsEditingAndDiscoveryWithoutUI() async throws {
        let engine=try WorkspaceEngine(),session:DaemonSession
        session=DaemonSession(engine:engine)
        let created=await session.handle(.init(id:"create",command:.create(parentID:nil,title:"Test",content:.note(body:"before"))))
        let id=try #require(created.resourceID)
        let opened=await session.handle(.init(id:"open",operation:.openDocument(id:id)))
        let doc=try #require(opened.document)
        let saved=await session.handle(.init(id:"save",operation:.saveDocument(document:doc,text:"after")))
        #expect(saved.document?.originalText=="after")
        #expect(saved.snapshot?.node(id)?.content.text=="after")
        let invalid=await session.handle(.init(version:99,id:"bad"))
        #expect(invalid.error != nil)
    }
    @Test func loopbackRejectsWrongStateAndRetainsEarlyCallback() async throws {
        let callback=OAuthLoopback(state:"expected-state")
        let address=try await callback.start()
        let wrong=URL(string:address.absoluteString+"?state=wrong&code=not-real")!
        let (_,rejected)=try await URLSession.shared.data(from:wrong)
        #expect((rejected as? HTTPURLResponse)?.statusCode==400)
        let valid=URL(string:address.absoluteString+"?state=expected-state&code=test-code&client_id=test-client")!
        let (page,accepted)=try await URLSession.shared.data(from:valid)
        #expect((accepted as? HTTPURLResponse)?.statusCode==200)
        #expect((accepted as? HTTPURLResponse)?.value(forHTTPHeaderField:"Content-Type")?.contains("text/html")==true)
        #expect((accepted as? HTTPURLResponse)?.value(forHTTPHeaderField:"Cache-Control")=="no-store")
        let html=String(decoding:page,as:UTF8.self)
        #expect(html.contains("Return to Sting") && html.contains("sting://open"))
        #expect(html.contains("history.replaceState"))
        #expect(!html.contains("test-code") && !html.contains("expected-state"))
        let result=try await callback.wait()
        #expect(result["code"]=="test-code")
    }
    @Test func separateDaemonProcessRunsAndPersistsAResource() async throws {
        let binary=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/out/Products/Debug/stingd")
        guard FileManager.default.isExecutableFile(atPath:binary.path) else { return }
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let arguments=["--store",dir.appendingPathComponent("state.json").path,"--no-monitor"]
        let client=StdioWorkspaceClient()
        try await client.start(executable:binary,arguments:arguments)
        let id=try #require(await client.send(.create(parentID:nil,title:"Persisted",content:.note(body:"first"))))
        let document=try #require(await client.openDocument(id))
        _ = try await client.saveDocument(document,text:"saved across restart")
        await client.shutdown()
        let restarted=StdioWorkspaceClient()
        try await restarted.start(executable:binary,arguments:arguments)
        #expect(try await restarted.openDocument(id)?.originalText=="saved across restart")
        await restarted.shutdown()
    }
}
