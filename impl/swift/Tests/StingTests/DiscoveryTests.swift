import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

struct DiscoveryTests {
    @Test func oldAutomaticShortcutsMoveIntoFilesystemAndKeepConversations() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let config = LocalBrowsingConfiguration(includedDirectories: ["/", "~"],
            projectSearchDirectories: ["~/Developer", "~/Projects", "~/Code", "~/Desktop"])
        let file = home.appendingPathComponent("workspace.json")
        let projectPath = home.appendingPathComponent("Desktop/Example").path
        let projectID = DiscoveryIdentity.file(projectPath)
        let roots = LocalFilesProvider.roots(home: home, parentID: "work", configuration: config)
        let homeID = try #require(roots.first { $0.content == .directory(path: home.path) }).id
        let diskID = try #require(roots.first { $0.content == .directory(path: "/") }).id
        let duplicateID = DiscoveryIdentity.localChild(parentID: diskID, path: home.path)
        let snapshot = WorkspaceSnapshot(nodes: [
            ResourceNode(id: "work", title: "Work", content: .workspace),
            ResourceNode(id: "mac", parentID: "work", title: "Mac", content: .machine(host: .local)),
            ResourceNode(id: projectID, parentID: "work", title: "Example", content: .project(path: projectPath)),
            ResourceNode(id: "chat", parentID: projectID, title: "Discussion", content: .conversation),
            ResourceNode(id: "home-chat", parentID: homeID, title: "Home discussion", content: .conversation),
            ResourceNode(id: duplicateID, parentID: diskID, title: "Cached home", content: .directory(path: home.path)),
            ResourceNode(id: "cached-chat", parentID: duplicateID, title: "Cached discussion", content: .conversation),
            ResourceNode(id: "custom", parentID: "work", title: "My shortcut", content: .directory(path: projectPath))
        ] + roots)
        try WireCodec.encoder().encode(snapshot).write(to: file)
        try WireCodec.encoder().encode(config).write(to: home.appendingPathComponent(LocalBrowsingConfiguration.filename))
        let engine = try WorkspaceEngine(file: file, projectsHome: home)
        let migrated = await engine.snapshot()
        #expect(Set(migrated.children(of: "work").map(\.id)) == ["mac", "custom"])
        #expect(migrated.node("chat")?.parentID == projectID)
        #expect(migrated.node("home-chat")?.parentID == DiscoveryIdentity.file(home.path))
        #expect(migrated.node("cached-chat")?.parentID == DiscoveryIdentity.file(home.path))
        #expect(migrated.node(projectID)?.parentID == DiscoveryIdentity.file(home.appendingPathComponent("Desktop").path))
        #expect(migrated.ancestors(of: projectID).contains { $0.id == "mac" })
        try migrated.validate()
        await engine.shutdown()
        let reopened = try WorkspaceEngine(file: file, projectsHome: home)
        #expect(Set(await reopened.snapshot().children(of: "work").map(\.id)) == ["mac", "custom"])
        await reopened.shutdown()
    }

    @Test func machineListsActualRootAndMovesLegacyWorkspaceItemsWithoutDeletingThem() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let original = WorkspaceSnapshot(nodes: [
            ResourceNode(id: "workspace", title: "Work", content: .workspace),
            ResourceNode(id: "mac", parentID: "workspace", title: "Mac", content: .machine(host: .local)),
            ResourceNode(id: "chat", parentID: "mac", title: "Discussion", content: .conversation),
            ResourceNode(id: "project", parentID: "mac", title: "Saved project", content: .project(path: directory.path)),
            ResourceNode(id: "reply", parentID: "chat", title: "Reply", content: .message(role: .assistant, body: "Keep me"))
        ])
        try WireCodec.encoder().encode(original).write(to: file)
        let engine = try WorkspaceEngine(file: file,
            sshDiscovery: SSHDiscovery(config: directory.appendingPathComponent("absent")))
        try await engine.discover("mac")
        let snapshot = await engine.snapshot()
        #expect(snapshot.node("chat")?.parentID == "workspace")
        #expect(snapshot.node("project")?.parentID == "workspace")
        #expect(snapshot.node("reply")?.content.text == "Keep me")
        #expect(Set(snapshot.children(of: "mac").map(\.title)) == Set(try FileManager.default.contentsOfDirectory(atPath: "/")))
        try snapshot.validate()
        await engine.shutdown()
        let reopened = try WorkspaceEngine(file: file)
        #expect(await reopened.snapshot().node("chat")?.parentID == "workspace")
        await reopened.shutdown()
    }

    @Test func refreshTracksFileTypeChangesAndKeepsSavedChats() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString
        ).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("item")
        try Data("original".utf8).write(to: path)
        let engine = try WorkspaceEngine(
            projectsHome: directory,
            browsing: .init(includedDirectories: ["~"], projectSearchDirectories: []))
        let home = try #require(
            await engine.snapshot().nodes.first { $0.content == .directory(path: directory.path) })
        try await engine.discover(home.id)
        let item = try #require(await engine.snapshot().children(of: home.id).first)
        let discoveredPath = item.content.text
        try await engine.discover(item.id)
        let chat = try #require(
            await engine.send(
                .create(parentID: item.id, title: "Saved discussion", content: .conversation)))
        _ = try await engine.send(.rename(id: item.id, title: "My label"))
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        let childPath = path.appendingPathComponent("child.txt")
        try Data("child".utf8).write(to: childPath)
        try await engine.discover(home.id)
        #expect(await engine.snapshot().node(item.id)?.content == .directory(path: discoveredPath))
        #expect(await engine.snapshot().node(item.id)?.title == "My label")
        try await engine.discover(item.id)
        let child = try #require(
            await engine.snapshot().children(of: item.id).first { $0.title == "child.txt" })
        let nestedChat = try #require(
            await engine.send(
                .create(parentID: child.id, title: "Nested discussion", content: .conversation)))
        try FileManager.default.removeItem(at: path)
        try Data("new file".utf8).write(to: path)
        try await engine.discover(home.id)
        let refreshed = await engine.snapshot()
        #expect(refreshed.node(item.id)?.content == .artifact(path: discoveredPath))
        #expect(refreshed.node(chat)?.parentID == item.id)
        #expect(refreshed.node(child.id) == nil)
        #expect(refreshed.node(nestedChat) != nil)
        try refreshed.validate()
        await engine.shutdown()
    }

    @Test func refreshingBinaryReplacementClearsOldTextPreview() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("item")
        try Data("old text".utf8).write(to: path)
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "Item", content: .artifact(path: path.path))))
        try await engine.discover(id)
        #expect(
            await engine.snapshot().node(id)?.content
                == .textFile(path: path.path, body: "old text"))
        try Data([0, 1, 2, 3, 0, 255]).write(to: path)
        try await engine.discover(id)
        #expect(await engine.snapshot().node(id)?.content == .artifact(path: path.path))
        await engine.shutdown()
    }

    @Test func localBrowsingRootsComeFromConfigurationAndListActualContents() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("chosen"), withIntermediateDirectories: true)
        let config = LocalBrowsingConfiguration(
            includedDirectories: ["/", "~/chosen"], projectSearchDirectories: [])
        let engine = try WorkspaceEngine(projectsHome: directory, browsing: config)
        let initial = await engine.snapshot(), machine = try #require(initial.localMachine)
        let roots = initial.children(of: try #require(initial.primaryWorkspace?.id)).filter { if case .directory = $0.content { return true }; return false }
        #expect(roots.map(\.title) == ["/", "chosen"])
        let root = try #require(roots.first)
        try await engine.discover(root.id)
        #expect(
            Set(await engine.snapshot().children(of: root.id).map(\.title))
                == Set(try FileManager.default.contentsOfDirectory(atPath: "/")))
        let file = directory.appendingPathComponent(LocalBrowsingConfiguration.filename)
        try JSONEncoder().encode(config).write(to: file)
        #expect(
            try LocalBrowsingConfiguration.load(from: file).includedDirectories
                == config.includedDirectories)
        await engine.shutdown()
    }
    @Test func refreshingDirectoryReconcilesFilesAndRetainsSavedChats() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let oldFile = directory.appendingPathComponent("old.txt"),
            newFile = directory.appendingPathComponent("new.txt")
        try Data("old".utf8).write(to: oldFile)
        let engine = try WorkspaceEngine(
            projectsHome: directory,
            browsing: .init(includedDirectories: ["~"], projectSearchDirectories: []))
        let home = try #require(
            await engine.snapshot().nodes.first { $0.content == .directory(path: directory.path) })
        try await engine.discover(home.id)
        let old = try #require(
            await engine.snapshot().children(of: home.id).first { $0.title == "old.txt" })
        let chat = try #require(
            await engine.send(
                .create(parentID: old.id, title: "Keep this discussion", content: .conversation)))
        try FileManager.default.removeItem(at: oldFile)
        try Data("new".utf8).write(to: newFile)
        try await engine.discover(home.id)
        let refreshed = await engine.snapshot()
        #expect(refreshed.node(old.id) == nil)
        #expect(refreshed.children(of: home.id).contains { $0.title == "new.txt" })
        #expect(refreshed.node(chat)?.parentID == home.id)
        try refreshed.validate()
        await engine.shutdown()
    }
    @Test func localFilesystemRootsRestoreTheirMachineInsteadOfFollowingMisplacedParents()
        async throws
    {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let machine = ResourceNode(id: "mac", title: "Mac", content: .machine(host: .local))
        let remote = ResourceNode(id: "server", title: "Server", content: .machine(host: "server"))
        let config = LocalBrowsingConfiguration(includedDirectories: ["/", "~"])
        var roots = LocalFilesProvider.roots(home: directory, parentID: machine.id, configuration: config)
        for index in roots.indices { roots[index].parentID = remote.id }
        let original = WorkspaceSnapshot(nodes: [machine, remote] + roots)
        try WireCodec.encoder().encode(original).write(to: file)
        let engine = try WorkspaceEngine(
            file: file,
            sshDiscovery: SSHDiscovery(config: directory.appendingPathComponent("absent")),
            projectsHome: directory, browsing: config)
        let restored = await engine.snapshot()
        for root in roots {
            #expect(restored.node(root.id)?.parentID == restored.primaryWorkspace?.id)
            #expect(restored.node(root.id)?.remoteFileSource == nil)
            await #expect(throws: WorkspaceError.self) {
                try await engine.send(.move(id: root.id, parentID: remote.id))
            }
            await #expect(throws: WorkspaceError.self) {
                try await engine.send(.moveMany(ids: [root.id], parentID: remote.id))
            }
        }
        let disk = try #require(
            restored.children(of: try #require(restored.primaryWorkspace?.id)).first { $0.content == .directory(path: "/") })
        try await engine.discover(disk.id)
        let entries = await engine.snapshot().children(of: disk.id)
        let actual = try FileManager.default.contentsOfDirectory(atPath: "/")
        #expect(Set(entries.map(\.title)) == Set(actual))
        #expect(entries.allSatisfy { $0.remoteFileSource == nil })
        await engine.shutdown()
    }

    @Test func sshCollectionGroupsExistingHostsPreservesChildrenAndSurvivesRename() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = directory.appendingPathComponent("ssh-config")
        try "Host existing new-host\n HostName example.invalid\n".write(
            to: config, atomically: true, encoding: .utf8)
        let file = directory.appendingPathComponent("workspace.json")
        let initial = WorkspaceSnapshot(nodes: [
            ResourceNode(id: "work", title: "Work", content: .workspace),
            ResourceNode(
                id: "mac", parentID: "work", title: "Mac", content: .machine(host: "localhost")),
            ResourceNode(
                id: "ssh:existing", parentID: "mac", title: "My renamed server",
                content: .machine(host: "existing")),
            ResourceNode(
                id: "history", parentID: "ssh:existing", title: "Saved chat", content: .conversation
            ),
        ])
        try WireCodec.encoder().encode(initial).write(to: file)
        let engine = try WorkspaceEngine(
            file: file, sshDiscovery: SSHDiscovery(config: config), projectsHome: directory)
        try await engine.discover("mac")
        let grouped = await engine.snapshot()
        let group = try #require(grouped.nodes.first(where: { $0.collection?.source == .ssh }))
        #expect(group.title == "SSH" && group.parentID == "work")
        #expect(grouped.node("ssh:existing")?.parentID == group.id)
        #expect(grouped.node("ssh:existing")?.title == "My renamed server")
        #expect(grouped.node("ssh:new-host")?.parentID == group.id)
        #expect(grouped.node("history")?.parentID == "ssh:existing")
        _ = try await engine.send(.rename(id: group.id, title: "Servers"))
        try await engine.discover(group.id)
        let refreshed = await engine.snapshot()
        #expect(refreshed.nodes.filter { $0.collection?.source == .ssh }.count == 1)
        #expect(refreshed.node(group.id)?.title == "Servers")
        let restored = try WorkspaceEngine(
            file: file, sshDiscovery: SSHDiscovery(config: config), projectsHome: directory)
        #expect(await restored.snapshot().node(group.id)?.collection == group.collection)
    }

    @Test func sshCollectionIsNotCreatedWithoutAnyHosts() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        let engine = try WorkspaceEngine(
            sshDiscovery: SSHDiscovery(config: directory.appendingPathComponent("absent")),
            projectsHome: directory)
        let localID = try #require(await engine.snapshot().localMachine?.id)
        try await engine.discover(localID)
        let snapshot = await engine.snapshot()
        #expect(snapshot.nodes.allSatisfy { $0.collection?.source != .ssh })
        #expect(Set(snapshot.children(of: try #require(snapshot.localMachine?.id)).map(\.title))
            == Set(try FileManager.default.contentsOfDirectory(atPath: "/")))
        #expect(await engine.snapshot().nodes.allSatisfy { $0.collection?.source != .ssh })
    }

    @Test func freshWorkspaceContainsOnlyLiveMachineAndKeepsIDsAcrossRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file)
        let snapshot = await engine.snapshot()
        let machine = try #require(snapshot.localMachine)
        #expect(machine.title == (Host.current().localizedName ?? ProcessInfo.processInfo.hostName))
        #expect(snapshot.nodes.count == 2)
        #expect(snapshot.nodes.filter { $0.id.hasPrefix("filesystem:") }.isEmpty)
        #expect(LocalBrowsingConfiguration().includedDirectories.isEmpty)
        #expect(LocalBrowsingConfiguration().projectSearchDirectories.isEmpty)
        #expect(machine.parentID == snapshot.primaryWorkspace?.id)
        #expect(machine.id != "local" && snapshot.primaryWorkspace?.id != "workspace")
        let restored = try WorkspaceEngine(file: file)
        #expect(await restored.snapshot().nodes.map(\.id) == snapshot.nodes.map(\.id))
    }

    @Test func legacyGroupsFlattenWithoutLosingChatsFilesOrUserFolders() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        var chat = ResourceNode(
            id: "real-chat", parentID: "chats", title: "My actual chat", content: .conversation)
        chat.contextIDs = ["projects", "machine", "projects"]
        let original = WorkspaceSnapshot(nodes: [
            ResourceNode(id: "root", title: "Work", content: .workspace),
            ResourceNode(
                id: "machine", parentID: "root", title: "My Mac",
                content: .machine(host: "localhost")),
            ResourceNode(
                id: "chats", parentID: "machine", title: "Conversations", content: .folder),
            ResourceNode(id: "projects", parentID: "machine", title: "Projects", content: .folder),
            ResourceNode(
                id: "files", parentID: "machine", title: "User renamed this", content: .folder),
            chat,
            ResourceNode(
                id: "answer", parentID: chat.id, title: "Answer",
                content: .message(role: .assistant, body: "Keep this")),
            ResourceNode(
                id: "project", parentID: "projects", title: "Repository",
                content: .project(path: "/tmp/untouched")),
        ])
        let originalBytes = try WireCodec.encoder().encode(original)
        try originalBytes.write(to: file)
        let engine = try WorkspaceEngine(file: file)
        let result = await engine.snapshot()
        #expect(result.node("chats") == nil && result.node("projects") == nil)
        #expect(result.node("files")?.title == "User renamed this")
        #expect(result.node(chat.id)?.parentID == "root")
        #expect(result.node(chat.id)?.contextIDs == ["machine"])
        #expect(result.node("answer")?.content.text == "Keep this")
        #expect(result.node("project")?.parentID == "root")
        #expect(result.node("project")?.content == .project(path: "/tmp/untouched"))
        try result.validate()
        #expect(
            try Data(contentsOf: file.appendingPathExtension("before-group-cleanup.json"))
                == originalBytes)
        let restored = try WorkspaceEngine(file: file)
        #expect(await restored.snapshot().nodes.map(\.id) == result.nodes.map(\.id))
    }

    @Test func discoveredResourcesUseTheirActualParentInsteadOfSeedIDs() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = home.appendingPathComponent("Projects/RealProject")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try "module test".write(
            to: project.appendingPathComponent("go.mod"), atomically: true, encoding: .utf8)
        let parent = ResourceNode(
            id: UUID().uuidString, title: "Mac", content: .machine(host: "localhost"))
        let projects = LocalFilesProvider.projects(
            home: home, parentID: parent.id,
            configuration: .init(projectSearchDirectories: ["~/Projects"]))
        #expect(projects.count == 1 && projects[0].parentID == parent.id)
        let config = home.appendingPathComponent("ssh-config")
        try "Host real-host\n HostName example.invalid\n".write(
            to: config, atomically: true, encoding: .utf8)
        let hosts = try await SSHDiscovery(config: config).children(of: parent)
        #expect(hosts.count == 1 && hosts[0].parentID == parent.id)
        #expect(hosts[0].content == .machine(host: "real-host"))
    }

    @Test func localQuickViewAndExpansionDoNotDependOnReservedIDs() {
        let root = ResourceNode(title: "Work", content: .workspace)
        let machine = ResourceNode(
            parentID: root.id, title: "Mac", content: .machine(host: "localhost"))
        let file = ResourceNode(
            parentID: machine.id, title: "Readme", content: .note(body: "Real content"))
        let snapshot = WorkspaceSnapshot(nodes: [root, machine, file])
        var state = CanvasState()
        state.quickView = .local
        #expect(
            WorkspaceLayout().rows(snapshot: snapshot, state: state).map { $0.0.id } == [
                root.id, machine.id, file.id,
            ])
        state.collapsed.insert(machine.id)
        #expect(
            WorkspaceLayout().rows(snapshot: snapshot, state: state).map { $0.0.id } == [
                root.id, machine.id,
            ])
    }

    @Test func oversizedSSHIncludeDoesNotDiscardOtherAliases() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = folder.appendingPathComponent("config")
        try "Host build\nInclude oversized.conf\nInclude valid.conf\n".write(
            to: config, atomically: true, encoding: .utf8)
        var oversized = Data("Host must-not-be-imported\n".utf8)
        oversized.append(Data(repeating: 32, count: 2 * 1024 * 1024))
        try oversized.write(to: folder.appendingPathComponent("oversized.conf"))
        try "Host staging\n".write(
            to: folder.appendingPathComponent("valid.conf"), atomically: true, encoding: .utf8)
        #expect(try SSHDiscovery(config: config).aliases() == ["build", "staging"])
    }

    @Test func sshAliasesAreLocalAndIgnoreWildcardPatterns() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = folder.appendingPathComponent("config")
        try
            "Host build staging\n HostName example.invalid\nHost * !internal *.corp\nInclude extra.conf\n"
            .write(to: config, atomically: true, encoding: .utf8)
        try "Host research\nInclude config\n".write(
            to: folder.appendingPathComponent("extra.conf"), atomically: true, encoding: .utf8)
        #expect(try SSHDiscovery(config: config).aliases() == ["build", "research", "staging"])
        #expect(SSHCommandProvider.quote("a'b") == "'a'\\''b'")
    }
    @Test func filesExpandLazilyWithStableIDs() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "hello".write(
            to: folder.appendingPathComponent("visible.txt"), atomically: true, encoding: .utf8)
        try "hidden".write(
            to: folder.appendingPathComponent(".secret"), atomically: true, encoding: .utf8)
        let node = ResourceNode(
            id: "project", title: "Project", content: .project(path: folder.path))
        let provider = LocalFilesProvider()
        let first = try await provider.children(of: node),
            second = try await provider.children(of: node)
        #expect(first.count == 2)
        #expect(first.first(where: { $0.title == ".secret" })?.isHidden == true)
        #expect(first.first?.id == second.first?.id)
        #expect(first.first?.parentID == node.id)
    }
    @Test func newlyRegisteredCommandsReceiveDefaultBindings() throws {
        let registry = try CommandRegistry(
            definitions: CommandRegistry.catalog + [
                CommandDefinition(CommandID(rawValue: "custom"), "Custom Action")
            ])
        let key = try #require(registry.binding(for: CommandID(rawValue: "custom")))
        #expect(key.hasPrefix("cmd+ctrl+alt+"))
        #expect(registry.resolve(key, scope: .normal) == CommandID(rawValue: "custom"))
        let disabled = try registry.applying(KeymapDocument(bindings: ["custom": ""]))
        #expect(disabled.binding(for: CommandID(rawValue: "custom")) == nil)
    }
}
