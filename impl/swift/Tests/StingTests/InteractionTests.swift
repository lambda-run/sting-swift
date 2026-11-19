import Testing
import Foundation
import StingProtocol
import StingRender
import StingRuntime
import StingProviders
import Security

struct InteractionTests {
    @Test func attentionAvatarRespectsReducedMotionAndKeepsStateSeparate() throws {
        func draw(_ state: AvatarState, _ time: Double, _ reduced: Bool) -> Data {
            var list = DisplayList(width: 64, height: 64)
            AvatarRenderer.draw(
                state: state, normal: "normal.png", attention: "blue.png", in: Rect(10, 10, 40, 40),
                time: time, reducedMotion: reduced, into: &list)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return try! encoder.encode(list)
        }
        #expect(draw(.normal, 0, false) == draw(.normal, 1, false))
        #expect(draw(.attention, 0, true) == draw(.attention, 1, true))
        #expect(draw(.attention, 0, false) != draw(.attention, 1, false))
        var list = DisplayList(width: 64, height: 64)
        AvatarRenderer.draw(
            state: .attention, normal: "normal.png", attention: "blue.png",
            in: Rect(10, 10, 40, 40), time: 0, reducedMotion: false, into: &list)
        #expect(
            list.commands.contains {
                if case .imageGlow = $0 { return true }
                return false
            })
        #expect(
            !list.commands.contains {
                if case .ellipse = $0 { return true }
                return false
            })
    }
    @Test func metricsScaleUnitsAndGroupLargeCounts() {
        #expect(MetricFormatting.count(12345) == "12,345")
        #expect(MetricFormatting.count(-1234567) == "-1,234,567")
        #expect(MetricFormatting.bytes(13_286_600_000) == "13.3 GB")
        #expect(MetricFormatting.rate(12_000_000) == "12.0 MB/s")
        #expect(MetricFormatting.decimal(12400.4) == "12,400.4")
    }
    @Test func editingNeverRoutesDestructiveKeysIntoWorkspace() {
        for focus in [CommandFocus.textInput, .document, .dialog] {
            #expect(!CommandFocusPolicy.allows(.remove, in: focus))
            #expect(!CommandFocusPolicy.allows(.rename, in: focus))
            #expect(!CommandFocusPolicy.allows(.cancel, in: focus))
        }
        #expect(CommandFocusPolicy.allows(.remove, in: .workspace))
        #expect(CommandFocusPolicy.allows(.save, in: .document))
        #expect(!CommandFocusPolicy.allows(.save, in: .textInput))
        #expect(CommandFocusPolicy.allows(.palette, in: .textInput))
    }
    @Test func rowsUseTheirOwnSlotsWithoutColumnHeaders() {
        let mac = ResourceNode(
            id: "mac", title: "Mac", content: .machine(host: "localhost"),
            metrics: Metrics(receiveBytesPerSecond: 12_000_000, sendBytesPerSecond: 4_000_000))
        let agent = ResourceNode(
            id: "agent", parentID: "mac", title: "ChatGPT", content: .agent(provider: "test"),
            metrics: Metrics(tokensPerSecond: 40))
        let snapshot = WorkspaceSnapshot(nodes: [mac, agent])
        var state = CanvasState()
        state.expanded = ["mac"]
        state.sidebar = false
        let list = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 1200, height: 800, frames: [:])
        let strings = list.commands.compactMap { command -> String? in
            switch command {
            case .text(_, let value, _, _, _), .rightText(_, let value, _, _, _): return value
            default: return nil
            }
        }
        #expect(
            !strings.contains("NAME") && !strings.contains("STATUS") && !strings.contains("CPU"))
        #expect(strings.contains("↓ 12.0 MB/s"))
        #expect(strings.contains("↑ 4.0 MB/s"))
        #expect(strings.contains("40.0 tok/s"))
        #expect(strings.contains("idle"))
    }
    @Test func slotsPreferRelevantAvailableMetricsAndKeepManualOrder() {
        let agent = ResourceNode(
            id: "agent", title: "Worker", content: .agent(provider: "test"),
            metrics: Metrics(tokens: 25, tokensPerSecond: 12, memoryBytes: 1024))
        let snapshot = WorkspaceSnapshot(nodes: [agent])
        var slots = MetricSlots()
        #expect(slots.resolve(agent, snapshot: snapshot) == [.status, .tps, .ram, .tokens])
        slots.overrides[agent.id] = [.ram, .tps]
        #expect(slots.resolve(agent, snapshot: snapshot) == [.ram, .tps])
    }
    @Test func sortingKeepsParentsAndMissingValuesLast() {
        let root = ResourceNode(id: "r", title: "Root", content: .folder)
        let a = ResourceNode(
            id: "a", parentID: "r", title: "Small", content: .folder, metrics: Metrics(tokens: 1))
        let b = ResourceNode(
            id: "b", parentID: "r", title: "Large", content: .folder, metrics: Metrics(tokens: 10))
        let c = ResourceNode(id: "c", parentID: "r", title: "Unknown", content: .folder)
        var state = CanvasState()
        state.expanded = ["r"]
        state.sortColumn = .tokens
        #expect(
            WorkspaceLayout().rows(snapshot: .init(nodes: [root, a, c, b]), state: state).map {
                $0.0.id
            } == ["r", "b", "a", "c"])
    }
    @Test func approvalGateDoesNotTreatShellSyntaxAsARead() {
        #expect(!ApprovalMode.automatic.requiresShellApproval("ls -la"))
        for value in [
            "ls; rm file", "ls $(touch file)", "echo hello > file", "curl https://example.com",
            "sleep 60",
        ] {
            #expect(ApprovalMode.automatic.requiresShellApproval(value))
        }
        #expect(ApprovalMode.ask.requiresShellApproval("pwd"))
        for command in ["pwd", "ls", "ls -la", "uname -a"] {
            #expect(!ApprovalMode.automatic.requiresShellApproval(command, remote: true))
            #expect(ApprovalMode.ask.requiresShellApproval(command, remote: true))
        }
        for command in [
            "ls && rm file", "ls `touch file`", "ls > file", "ls\nrm file", "cd ~ && ls",
            "date -s tomorrow", "date 11021200",
        ] {
            #expect(ApprovalMode.automatic.requiresShellApproval(command, remote: true))
        }
    }
    @Test func themeOnlyChangesSemanticColors() throws {
        #expect(ColorTheme.gruvbox.resolve(.background) == Ink.hex(0x282828))
        let literal = Ink(0.085, 0.09, 0.105)
        #expect(ColorTheme.gruvbox.resolve(literal) == literal)
        var appearance = Appearance()
        appearance.theme = .mirage
        appearance.glass = true
        #expect(
            try JSONDecoder().decode(Appearance.self, from: JSONEncoder().encode(appearance))
                == appearance)
    }
    @Test func connectionStateRoundTripsAndReplacesAnExistingProvider() throws {
        var state = ConnectionVault.State()
        state.upsert(
            .init(
                name: "Local",
                endpoint: .init(baseURL: "http://127.0.0.1:8317/v1", model: "a", style: .openAI)))
        state.upsert(
            .init(
                name: "Local",
                endpoint: .init(baseURL: "http://127.0.0.1:8317/v1", model: "b", style: .openAI)))
        #expect(state.entries.count == 1)
        #expect(state.selected == "Local")
        #expect(
            try JSONDecoder().decode(ConnectionVault.State.self, from: JSONEncoder().encode(state))
                == state)
    }
    @Test func localStorageRestoresConnectionAndModelInNewVault() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = CredentialStore(directory: directory)
        try storage.select(.localJSON)
        var state = ConnectionVault.State()
        state.selected = "ChatGPT plan"
        state.chatGPTModel = "test-model"
        let first = ConnectionVault(service: "fixture", storage: storage)
        try await first.save(state)
        let second = ConnectionVault(
            service: "fixture", storage: CredentialStore(directory: directory))
        #expect(try await second.load() == state)
    }
    @Test func migrationRemovesSamplesAndRetainsRealChildren() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("workspace.json")
        let original = WorkspaceSnapshot(nodes: [
            ResourceNode(id: "workspace", title: "My workspace", content: .workspace),
            ResourceNode(id: "demo", title: "Example", content: .workspace, isDemo: true),
            ResourceNode(
                id: "real", parentID: "demo", title: "My actual chat", content: .conversation),
        ])
        try WireCodec.encoder().encode(original).write(to: file)
        let engine = try WorkspaceEngine(file: file)
        let migrated = await engine.snapshot()
        #expect(migrated.node("demo") == nil)
        #expect(migrated.node("real")?.parentID == "workspace")
        #expect(
            FileManager.default.fileExists(
                atPath: file.appendingPathExtension("before-example-cleanup.json").path))
        try migrated.validate()
        let fresh = try WorkspaceEngine()
        #expect(await fresh.snapshot().nodes.allSatisfy { !$0.isDemo })
    }
    @Test func slotsUseSharedAnchorsEvenWhenRowsHaveDifferentSlotCounts() {
        let a = ResourceNode(
            id: "a", title: "A", content: .machine(host: "local"),
            metrics: Metrics(memoryBytes: 10_000, receiveBytesPerSecond: 1_000))
        let b = ResourceNode(
            id: "b", title: "B", content: .agent(provider: "x"), metrics: Metrics(tokens: 5))
        var state = CanvasState()
        state.sidebar = false
        state.workspaceLineNumbers = .off // This check measures metric columns, not the row-number gutter.
        let list = WorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(nodes: [a, b]), state: state, width: 1200, height: 800,
            frames: [:])
        let rects = list.commands.compactMap { command -> Rect? in
            if case .rightText(let r, _, _, _, _) = command { return r }
            return nil
        }
        #expect(rects.count == 4)
        #expect(rects[0].x == rects[2].x && rects[1].x == rects[3].x)
        #expect(Set(rects.map(\.width)).count == 1)
    }
    @Test func treeGuidesLeaveDisclosureIconsClear() {
        let root = ResourceNode(id: "r", title: "R", content: .folder)
        let child = ResourceNode(id: "c", parentID: "r", title: "C", content: .folder)
        let leaf = ResourceNode(id: "l", parentID: "c", title: "L", content: .note(body: ""))
        var state = CanvasState()
        state.expanded = ["r", "c"]
        state.sidebar = false
        let list = WorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(nodes: [root, child, leaf]), state: state, width: 1200,
            height: 800, frames: [:])
        let arrows = list.commands.compactMap { command -> Rect? in
            if case .icon(let r, let name, _) = command, name == .chevronDown { return r }
            return nil
        }
        let lines = list.commands.compactMap { command -> [Double]? in
            if case .line(let x1, let y1, let x2, let y2, _, _) = command {
                return [x1, y1, x2, y2]
            }
            return nil
        }
        for arrow in arrows {
            for l in lines {
                let intersects =
                    l[0] < arrow.x + arrow.width && l[2] > arrow.x && l[1] < arrow.y + arrow.height
                    && l[3] > arrow.y
                #expect(!intersects)
            }
        }
    }
    @Test func quickViewsKeepAncestorsAndExcludeOtherContent() {
        let root = ResourceNode(id: "r", title: "Root", content: .workspace)
        let a = ResourceNode(
            id: "a", parentID: "r", title: "Working", content: .process(command: "sleep"),
            status: .running)
        let b = ResourceNode(id: "b", parentID: "r", title: "Note", content: .note(body: "hello"))
        var state = CanvasState()
        state.quickView = .running
        #expect(
            WorkspaceLayout().rows(snapshot: WorkspaceSnapshot(nodes: [root, a, b]), state: state)
                .map { $0.0.id } == ["r", "a"])
        state.quickView = .files
        #expect(
            WorkspaceLayout().rows(snapshot: WorkspaceSnapshot(nodes: [root, a, b]), state: state)
                .map { $0.0.id } == ["r", "b"])
    }

    @Test func filteredViewsRespectManualCollapseAndUseMatchingArrows() {
        let workspace = ResourceNode(id: "workspace", title: "Workspace", content: .workspace)
        let local = ResourceNode(
            id: "local", parentID: "workspace", title: "Mac", content: .machine(host: "localhost"))
        let project = ResourceNode(
            id: "project", parentID: "local", title: "Project",
            content: .directory(path: "/tmp/project"))
        let file = ResourceNode(
            id: "file", parentID: "project", title: "readme.md", content: .note(body: "text"))
        let snapshot = WorkspaceSnapshot(nodes: [workspace, local, project, file])
        var state = CanvasState()
        state.quickView = .local
        state.expanded.insert("project")
        #expect(
            WorkspaceLayout().rows(snapshot: snapshot, state: state).contains { $0.0.id == "file" })
        state.expanded.remove("project")
        state.collapsed.insert("project")
        #expect(!state.isExpanded("project"))
        #expect(
            !WorkspaceLayout().rows(snapshot: snapshot, state: state).contains { $0.0.id == "file" }
        )
        state.quickView = .files
        #expect(!state.isExpanded("project"))
    }

}
