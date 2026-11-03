import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

struct DiscoveryTests {
    @Test func sshCollectionGroupsExistingHostsPreservesChildrenAndSurvivesRename() async throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let config=directory.appendingPathComponent("ssh-config")
        try "Host existing new-host\n HostName example.invalid\n".write(to:config,atomically:true,encoding:.utf8)
        let file=directory.appendingPathComponent("workspace.json")
        let initial=WorkspaceSnapshot(nodes:[
            ResourceNode(id:"work",title:"Work",content:.workspace),
            ResourceNode(id:"mac",parentID:"work",title:"Mac",content:.machine(host:"localhost")),
            ResourceNode(id:"ssh:existing",parentID:"mac",title:"My renamed server",content:.machine(host:"existing")),
            ResourceNode(id:"history",parentID:"ssh:existing",title:"Saved chat",content:.conversation)
        ])
        try WireCodec.encoder().encode(initial).write(to:file)
        let engine=try WorkspaceEngine(file:file,sshDiscovery:SSHDiscovery(config:config),projectsHome:directory)
        try await engine.discover("mac")
        let grouped=await engine.snapshot()
        let group=try #require(grouped.nodes.first(where:{$0.collection?.source == .ssh}))
        #expect(group.title=="SSH" && group.parentID=="mac")
        #expect(grouped.node("ssh:existing")?.parentID==group.id)
        #expect(grouped.node("ssh:existing")?.title=="My renamed server")
        #expect(grouped.node("ssh:new-host")?.parentID==group.id)
        #expect(grouped.node("history")?.parentID=="ssh:existing")
        _=try await engine.send(.rename(id:group.id,title:"Servers"))
        try await engine.discover(group.id)
        let refreshed=await engine.snapshot()
        #expect(refreshed.nodes.filter { $0.collection?.source == .ssh }.count==1)
        #expect(refreshed.node(group.id)?.title=="Servers")
        let restored=try WorkspaceEngine(file:file,sshDiscovery:SSHDiscovery(config:config),projectsHome:directory)
        #expect(await restored.snapshot().node(group.id)?.collection==group.collection)
    }

    @Test func sshCollectionIsNotCreatedWithoutAnyHosts() async throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine=try WorkspaceEngine(sshDiscovery:SSHDiscovery(config:directory.appendingPathComponent("absent")),projectsHome:directory)
        let localID=try #require(await engine.snapshot().localMachine?.id)
        try await engine.discover(localID)
        #expect(await engine.snapshot().nodes.count==4)
        #expect(await engine.snapshot().nodes.allSatisfy { $0.collection?.source != .ssh })
    }

    @Test func freshWorkspaceContainsOnlyLiveMachineAndKeepsIDsAcrossRestart() async throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let file=directory.appendingPathComponent("workspace.json")
        let engine=try WorkspaceEngine(file:file)
        let snapshot=await engine.snapshot()
        let machine=try #require(snapshot.localMachine)
        #expect(machine.title == (Host.current().localizedName ?? ProcessInfo.processInfo.hostName))
        #expect(snapshot.nodes.count == 4)
        #expect(snapshot.nodes.filter { $0.id.hasPrefix("filesystem:") }.count==2)
        #expect(machine.parentID == snapshot.primaryWorkspace?.id)
        #expect(machine.id != "local" && snapshot.primaryWorkspace?.id != "workspace")
        let restored=try WorkspaceEngine(file:file)
        #expect(await restored.snapshot().nodes.map(\.id) == snapshot.nodes.map(\.id))
    }

    @Test func legacyGroupsFlattenWithoutLosingChatsFilesOrUserFolders() async throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let file=directory.appendingPathComponent("workspace.json")
        var chat=ResourceNode(id:"real-chat",parentID:"chats",title:"My actual chat",content:.conversation)
        chat.contextIDs=["projects","machine","projects"]
        let original=WorkspaceSnapshot(nodes:[
            ResourceNode(id:"root",title:"Work",content:.workspace),
            ResourceNode(id:"machine",parentID:"root",title:"My Mac",content:.machine(host:"localhost")),
            ResourceNode(id:"chats",parentID:"machine",title:"Conversations",content:.folder),
            ResourceNode(id:"projects",parentID:"machine",title:"Projects",content:.folder),
            ResourceNode(id:"files",parentID:"machine",title:"User renamed this",content:.folder),
            chat,
            ResourceNode(id:"answer",parentID:chat.id,title:"Answer",content:.message(role:.assistant,body:"Keep this")),
            ResourceNode(id:"project",parentID:"projects",title:"Repository",content:.project(path:"/tmp/untouched"))
        ])
        let originalBytes=try WireCodec.encoder().encode(original)
        try originalBytes.write(to:file)
        let engine=try WorkspaceEngine(file:file)
        let result=await engine.snapshot()
        #expect(result.node("chats")==nil && result.node("projects")==nil)
        #expect(result.node("files")?.title=="User renamed this")
        #expect(result.node(chat.id)?.parentID=="machine")
        #expect(result.node(chat.id)?.contextIDs==["machine"])
        #expect(result.node("answer")?.content.text=="Keep this")
        #expect(result.node("project")?.parentID=="machine")
        #expect(result.node("project")?.content == .project(path:"/tmp/untouched"))
        try result.validate()
        #expect(try Data(contentsOf:file.appendingPathExtension("before-group-cleanup.json"))==originalBytes)
        let restored=try WorkspaceEngine(file:file)
        #expect(await restored.snapshot().nodes.map(\.id)==result.nodes.map(\.id))
    }

    @Test func discoveredResourcesUseTheirActualParentInsteadOfSeedIDs() async throws {
        let home=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project=home.appendingPathComponent("Projects/RealProject")
        try FileManager.default.createDirectory(at:project,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:home) }
        try "module test".write(to:project.appendingPathComponent("go.mod"),atomically:true,encoding:.utf8)
        let parent=ResourceNode(id:UUID().uuidString,title:"Mac",content:.machine(host:"localhost"))
        let projects=LocalFilesProvider.projects(home:home,parentID:parent.id)
        #expect(projects.count==1 && projects[0].parentID==parent.id)
        let config=home.appendingPathComponent("ssh-config")
        try "Host real-host\n HostName example.invalid\n".write(to:config,atomically:true,encoding:.utf8)
        let hosts=try await SSHDiscovery(config:config).children(of:parent)
        #expect(hosts.count==1 && hosts[0].parentID==parent.id)
        #expect(hosts[0].content == .machine(host:"real-host"))
    }

    @Test func localQuickViewAndExpansionDoNotDependOnReservedIDs() {
        let root=ResourceNode(title:"Work",content:.workspace)
        let machine=ResourceNode(parentID:root.id,title:"Mac",content:.machine(host:"localhost"))
        let file=ResourceNode(parentID:machine.id,title:"Readme",content:.note(body:"Real content"))
        let snapshot=WorkspaceSnapshot(nodes:[root,machine,file])
        var state=CanvasState(); state.quickView = .local
        #expect(WorkspaceLayout().rows(snapshot:snapshot,state:state).map { $0.0.id } == [root.id,machine.id,file.id])
        state.collapsed.insert(machine.id)
        #expect(WorkspaceLayout().rows(snapshot:snapshot,state:state).map { $0.0.id } == [root.id,machine.id])
    }

    @Test func sshAliasesAreLocalAndIgnoreWildcardPatterns() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let config=folder.appendingPathComponent("config")
        try "Host build staging\n HostName example.invalid\nHost * !internal *.corp\nInclude extra.conf\n".write(to:config,atomically:true,encoding:.utf8)
        try "Host research\nInclude config\n".write(to:folder.appendingPathComponent("extra.conf"),atomically:true,encoding:.utf8)
        #expect(try SSHDiscovery(config:config).aliases()==["build","research","staging"])
        #expect(SSHCommandProvider.quote("a'b")=="'a'\\''b'")
    }
    @Test func filesExpandLazilyWithStableIDs() async throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        try "hello".write(to:folder.appendingPathComponent("visible.txt"),atomically:true,encoding:.utf8)
        try "hidden".write(to:folder.appendingPathComponent(".secret"),atomically:true,encoding:.utf8)
        let node=ResourceNode(id:"project",title:"Project",content:.project(path:folder.path))
        let provider=LocalFilesProvider()
        let first=try await provider.children(of:node),second=try await provider.children(of:node)
        #expect(first.count==2)
        #expect(first.first(where:{$0.title==".secret"})?.isHidden==true)
        #expect(first.first?.id==second.first?.id)
        #expect(first.first?.parentID==node.id)
    }
    @Test func newlyRegisteredCommandsReceiveDefaultBindings() throws {
        let registry=try CommandRegistry(definitions:CommandRegistry.catalog+[CommandDefinition(CommandID(rawValue:"custom"),"Custom Action")])
        let key=try #require(registry.binding(for:CommandID(rawValue:"custom")))
        #expect(key.hasPrefix("cmd+ctrl+alt+"))
        #expect(registry.resolve(key,scope:.normal) == CommandID(rawValue:"custom"))
        let disabled=try registry.applying(KeymapDocument(bindings:["custom":""]))
        #expect(disabled.binding(for:CommandID(rawValue:"custom"))==nil)
    }
}
