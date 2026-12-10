import StingRender
import Foundation
import CoreText
import OneShotUI

/// The five authored source examples, mounted one at a time. The reusable lane
/// model/rendering remains in OneShotUI; this file owns sample data and captions.
public struct UILibraryRowGraphsState: Sendable {
    public enum Tab: String, CaseIterable, Sendable {
        case git, chat, ast, agent, deps
        public var title: String {
            switch self {
            case .git: "Git"
            case .chat: "Chat"
            case .ast: "AST"
            case .agent: "Agent run"
            case .deps: "Dependencies"
            }
        }
        public var description: String {
            switch self {
            case .git:
                "GitGraph, the built-in preset: refs, search, branch filter and compare. Click a commit for its diff; Shift+click a second to compare; right-click for actions."
            case .chat:
                "Editing a question or regenerating an answer forks a branch; the last message combines two. The active thread stays in the left lane; ‹ n / m › switches branches."
            case .ast:
                "A short snippet parsed into a syntax tree. Hover or focus a node to underline its exact characters in the code; hover a word in the code to find its node, click to select it."
            case .agent:
                "An agent run that fans out to three tools, joins, fails a test, fixes it and carries on."
            case .deps:
                "Packages above the packages they use: react is shared by four, so its lane merges in from all of them."
            }
        }
    }
    public enum Effect: Sendable {
        case git(UIGitGraph.Effect)
        case focusRow(String)
        case copyText(id: String, text: String)
        case announce(String)
    }
    public struct Geometry: Sendable {
        public let body, tabs, content, graph, code: Rect, height: Double
    }
    public struct CodeLine: Sendable {
        public let range: NSRange, runs: [StyledTextRun], offsets: [Double], text: String
    }
    public struct CodeToken: Sendable { public let range: NSRange, rect: Rect }
    public struct ChatFooterLayout: Sendable { public let actionsOffset, height: Double }
    public static func chatFooterLayout(
        contentWidth: Double, role: String, parentCount: Int, siblingCount: Int
    ) -> ChatFooterLayout {
        let metadata = (parentCount > 1 ? 160.0 : 0) + (siblingCount > 1 ? 96 : 0),
            actions = role == "user" ? 40.0 : 68.0
        let offset = metadata + actions > max(0, contentWidth - 12) ? 28.0 : 0
        return .init(actionsOffset: offset, height: 32 + offset)
    }
    public static let summary =
        "Any graph as a list: one row per node, with its edges in a narrow lane gutter (layoutLanes + LaneGraph). The same component draws a git history, a branching chat, a syntax tree, an agent run and a dependency graph; only renderRow changes."
    public static let id = "graphs.rows"
    public private(set) var tab: Tab = .git,
        navigation = UITabNavigation(ids: Tab.allCases.map(\.rawValue), selectedID: "git")
    public var git: UIGitGraphView?, chat: UIChatBranches?, ast: UIAstGraph?,
        agent: UILaneGraph<UIAgentLaneStep>?, dependencies: UILaneGraph<UIDependencyLanePackage>?
    public private(set) var gitBig = false, chatBig = false, pushes = 0, forks = 0, lastTime = 0.0,
        visible = false, reducedMotion = false, contentHeight = 700.0, geometry: Geometry?,
        descriptionLines: [String] = [], tabDescriptionLines: [String] = [], chatSummary = "",
        codeLines: [CodeLine] = [], codeTokens: [CodeToken] = [], copiedTextID: String?
    public var sampleProvider = true
    private var gitSample: UIGitSample?, largeGitSample: UIGitSample?,
        smallChat: [UIChatBranchMessage] = UIRowGraphSamples.chat,
        largeChat: [UIChatBranchMessage]?,
        pending: (request: UIGitGraph.Request, deadline: Double)?, effects: [Effect] = [],
        copiedTextUntil: Double?
    private var measuredWidth = -1.0, measuredViewport = -1.0, measuredTab: Tab?,
        measuredCoarse = false, bodyOffset = 0.0, tabOffset = 0.0, tabExtent = 94.0, coarse = false
    private var actualViewport: Rect?
    private var chatPreparedWidth = -1.0, chatRevision = -1,
        chatMarkdown: [String: MarkdownRenderer.Prepared] = [:],
        chatHeights: [String: Double] = [:], openTools = Set<String>(),
        chatToolLines: [String: [String]] = [:], chatToolbarHeight = 40.0,
        chatSummaryLines: [String] = [], chatSummaryWidth = -1.0, chatSummaryRevision = -1
    private var astPreparedWidth = -1.0, astSlice: [String: String] = [:],
        astTextWidths: [String: (kind: Double, label: Double)] = [:],
        agentLabels: [String: String] = [:], agentNameWidths: [String: Double] = [:],
        dependencyLabels: [String: String] = [:], astHintLines: [String] = [], astHintCache = "",
        gitBody: MarkdownRenderer.Prepared?
    public init() { mount(.git) }
    public var agentActivityIsVisible: Bool {
        guard tab == .agent, visible, !reducedMotion, let agent, let geometry,
            let viewport = actualViewport
        else { return false }
        for row in agent.renderedIndices() where agent.layout.rows[row].node.status == .active {
            guard let rect = agent.rowRect(row, in: geometry.graph) else { continue }
            let clipped = rect.clipped(to: geometry.graph).clipped(to: viewport)
            if clipped.width > 0, clipped.height > 0 { return true }
        }
        return false
    }
    public var isAnimating: Bool {
        navigation.isAnimating || git?.model.isAnimating == true
            || (visible
                && git?.diff?.isAnimating(at: lastTime, reducedMotion: reducedMotion) == true)
            || chat?.graph.isAnimating == true || ast?.graph.isAnimating == true
            || agent?.isAnimating == true || dependencies?.isAnimating == true
            || agentActivityIsVisible
    }
    public var nextDeadline: Double? {
        [
            pending?.deadline, copiedTextUntil, git?.model.nextDeadline,
            git?.diff?.feedbackDeadline, chat?.graph.nextDeadline, ast?.graph.nextDeadline,
            agent?.nextDeadline, dependencies?.nextDeadline,
        ].compactMap { $0 }.filter { $0 > lastTime }.min()
    }
    public mutating func takeEffects() -> [Effect] {
        defer { effects.removeAll(keepingCapacity: true) }
        drainGit()
        if let incoming = agent?.takeEffects() {
            for effect in incoming {
                if case .focusRow(let id) = effect {
                    effects.append(.focusRow("graphs.agent.row." + id))
                }
            }
        }
        if let incoming = dependencies?.takeEffects() {
            for effect in incoming {
                if case .focusRow(let id) = effect {
                    effects.append(.focusRow("graphs.deps.row." + id))
                }
            }
        }
        return effects
    }
    private mutating func mount(_ tab: Tab) {
        switch tab {
        case .git:
            let sample: UIGitSample
            if gitBig {
                if largeGitSample == nil { largeGitSample = UIGitSample(count: 50000, seed: 11) }
                sample = largeGitSample!
            } else {
                if gitSample == nil { gitSample = UIGitSample() }
                sample = gitSample!
            }
            var commits = sample.commits
            if pushes > 0 { for k in 1...pushes { Self.push(into: &commits, number: k) } }
            git = UIGitGraphView(
                UIGitGraph(
                    commits: commits, pin: ["main", "develop"], actions: .all, loadsCommit: true,
                    loadsDiff: true, now: UIGitSample.now + Double(pushes) * 420000))
        case .chat:
            if chatBig, largeChat == nil { largeChat = UIRowGraphSamples.chatHistory() }
            chat = UIChatBranches(messages: chatBig ? largeChat! : smallChat)
            chatPreparedWidth = -1
            chatRevision = -1
            chatSummaryRevision = -1
            chatMarkdown = [:]
            chatHeights = [:]
            openTools = []
            forks = 0
        case .ast:
            ast = try? UIAstGraph(source: UIRowGraphSamples.ast)
            astPreparedWidth = -1
            astSlice = Dictionary(
                uniqueKeysWithValues: (ast?.graph.layout.rows ?? []).map {
                    (
                        $0.node.id,
                        (UIRowGraphSamples.ast as NSString).substring(with: $0.node.ast.range)
                            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                    )
                })
            astTextWidths = Dictionary(
                uniqueKeysWithValues: (ast?.graph.layout.rows ?? []).map { row in
                    let node = row.node.ast,
                        kind = CTLineCreateWithAttributedString(
                            TextTypography.attributed(
                                [.init(node.kind, .text)], size: 12, mono: true)),
                        label = CTLineCreateWithAttributedString(
                            TextTypography.attributed(
                                [.init(node.label ?? "", .text)], size: 11, mono: true))
                    return (
                        node.id,
                        (
                            kind: ceil(CTLineGetTypographicBounds(kind, nil, nil, nil)),
                            label: ceil(CTLineGetTypographicBounds(label, nil, nil, nil)) + 16
                        )
                    )
                })
        case .agent:
            agent = UILaneGraph(
                layout: UILaneLayout(
                    UIRowGraphSamples.agent, options: .init(order: .input, direction: .up)))
            agentLabels = Dictionary(
                uniqueKeysWithValues: UIRowGraphSamples.agent.map { step in
                    (
                        step.id,
                        step.milliseconds.map {
                            String(format: "%.1f s", $0 / 1000).replacingOccurrences(
                                of: ".0 s", with: " s")
                        } ?? (step.status == .active ? "running" : "—")
                    )
                })
            agentNameWidths = Dictionary(
                uniqueKeysWithValues: UIRowGraphSamples.agent.map { step in
                    let line = CTLineCreateWithAttributedString(
                        TextTypography.attributed([.init(step.name, .text)], size: 13))
                    return (step.id, ceil(CTLineGetTypographicBounds(line, nil, nil, nil)))
                })
        case .deps:
            dependencies = UILaneGraph(
                layout: UILaneLayout(
                    UIRowGraphSamples.dependencies, options: .init(order: .topological)))
            dependencyLabels = Dictionary(
                uniqueKeysWithValues: UIRowGraphSamples.dependencies.map {
                    ($0.id, Self.bytes($0.size))
                })
        }
    }
    private mutating func unmount(at now: Double) {
        git?.model.unmount(at: now)
        drainGit()
        pending = nil
        copiedTextID = nil
        copiedTextUntil = nil
        gitBody = nil
        git = nil
        chat = nil
        ast = nil
        agent = nil
        dependencies = nil
        chatMarkdown = [:]
        chatHeights = [:]
        codeLines = []
        codeTokens = []
    }
    public mutating func select(_ tab: Tab, at now: Double) {
        guard now.isFinite, now >= lastTime, self.tab != tab else { return }
        lastTime = now
        unmount(at: now)
        self.tab = tab
        _ = navigation.select(tab.rawValue, at: now)
        mount(tab)
        measuredTab = nil
    }
    @discardableResult public mutating func tabKey(
        _ key: UITabNavigation.Key, at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard now.isFinite, now >= lastTime, !modifiers.reservesNavigation else { return false }
        let handled = navigation.key(key, at: now)
        if let raw = navigation.selectedID, let next = Tab(rawValue: raw), next != tab {
            select(next, at: now)
        }
        return handled
    }
    public mutating func setBig(_ big: Bool, at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        if tab == .git, gitBig != big {
            // CodeSection resets outer pushes, while GitGraphDemo's unkeyed
            // GitGraph keeps search/filter/selection and inner scroll ownership.
            gitBig = big
            pushes = 0
            let sample: UIGitSample
            if big {
                if largeGitSample == nil { largeGitSample = UIGitSample(count: 50000, seed: 11) }
                sample = largeGitSample!
            } else {
                if gitSample == nil { gitSample = UIGitSample() }
                sample = gitSample!
            }
            if var view = git {
                view.model.setReferenceNow(UIGitSample.now)
                view.model.replaceCommits(sample.commits, at: now)
                git = view
                drainGit()
            } else {
                mount(.git)
            }
        } else if tab == .chat, chatBig != big {
            chatBig = big
            chat = nil
            mount(.chat)
        }
        measuredTab = nil
    }
    private static func push(into commits: inout [UIGitCommit], number: Int) {
        guard let index = commits.firstIndex(where: { $0.refs.contains { $0.kind == .head } }),
            let ref = commits[index].refs.first(where: { $0.kind == .head })
        else { return }
        var next = UIGitSample.pushed(
            on: commits[index], at: UIGitSample.now + Double(number) * 420000, number: number)
        next.refs = [ref]
        commits[index].refs.removeAll { $0 == ref }
        commits.insert(next, at: 0)
    }
    public mutating func push(at now: Double) {
        guard now.isFinite, now >= lastTime, tab == .git, var view = git else { return }
        lastTime = now
        pushes += 1
        var commits = view.model.commits
        Self.push(into: &commits, number: pushes)
        view.model.setReferenceNow(UIGitSample.now + Double(pushes) * 420000)
        view.model.replaceCommits(commits, at: now)
        git = view
        drainGit()
    }
    private mutating func drainGit() {
        guard var view = git else { return }
        let incoming = view.model.takeEffects()
        git = view
        for effect in incoming {
            switch effect {
            case .load(let request):
                if sampleProvider {
                    let delay: Double
                    if case .commit = request.kind { delay = 0.26 } else { delay = 0.32 }
                    pending = (request, lastTime + delay)
                } else {
                    effects.append(.git(effect))
                }
            case .cancel(let generation):
                if pending?.request.generation == generation { pending = nil }
                if !sampleProvider { effects.append(.git(effect)) }
            case .focusRow(let id): effects.append(.focusRow("graphs.git.row." + id))
            default: effects.append(.git(effect))
            }
        }
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, viewportWidth: Double, coarse: Bool = false, at now: Double,
        visible: Bool, reducedMotion: Bool
    ) {
        guard
            [
                body.x, body.y, body.width, viewport.x, viewport.y, viewport.width, viewport.height,
                viewportWidth, now,
            ].allSatisfy(\.isFinite), body.width > 0, viewport.width >= 0, viewport.height >= 0,
            now >= lastTime
        else { return }
        lastTime = now
        self.coarse = coarse
        self.visible = visible
        self.reducedMotion = reducedMotion
        actualViewport = viewport
        navigation.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if !visible || copiedTextUntil.map({ now >= $0 }) == true {
            copiedTextID = nil
            copiedTextUntil = nil
        }
        if let work = pending, now >= work.deadline, var view = git {
            pending = nil
            let sample = gitBig ? largeGitSample : gitSample
            let files: [UIGitFileChange]
            switch work.request.kind {
            case .commit(let hash): files = sample?.files(for: hash) ?? []
            case .compare(let from, let to): files = sample?.files(from: from, to: to) ?? []
            }
            _ = view.model.complete(work.request, result: .success(files), at: now)
            git = view
        }
        _ = measure(width: body.width, viewportWidth: viewportWidth, coarse: coarse)
        let tabs = Rect(body.x, body.y + tabOffset, body.width, coarse ? 42 : 36),
            strip = UITabStripLayout(
                scrolling: Rect(0, 0, tabs.width, tabs.height), count: Tab.allCases.count,
                preferredExtent: tabExtent)
        navigation.prepare(
            frames: Tab.allCases.indices.map { strip.row($0) }, viewportLength: tabs.width, at: now)
        let content = Rect(
            body.x, body.y + bodyOffset, body.width, max(0, contentHeight - bodyOffset - 20))
        var graph = content, code = Rect(0, 0, 0, 0)
        switch tab {
        case .git:
            git?.model.advance(at: now, visible: visible, reducedMotion: reducedMotion)
            git?.prepare(in: content, coarse: coarse)
            graph = git?.layout?.graph ?? content
        case .chat:
            graph = Rect(content.x, content.y + chatToolbarHeight, content.width, 560)
            prepareChat(width: graph.width, at: now, visible: visible, reduced: reducedMotion)
        case .ast:
            let side = viewportWidth >= 768,
                w = side ? max(0, (content.width - 12) / 2) : content.width
            graph = Rect(content.x, content.y, w, 420)
            code = Rect(
                side ? content.x + w + 12 : content.x, side ? content.y : content.y + 432, w,
                max(0, content.height - (side ? 0 : 432)))
            _ = ast?.editGraph {
                $0.prepare(width: w, height: 420, rowHeight: coarse ? 44 : 32)
                $0.advance(at: now, visible: visible, reducedMotion: reducedMotion)
            }
            prepareCode(width: w)
        case .agent:
            agent?.prepare(
                width: content.width,
                height: min(420, Double(UIRowGraphSamples.agent.count) * (coarse ? 44 : 32)),
                rowHeight: coarse ? 44 : 32)
            agent?.advance(at: now, visible: visible, reducedMotion: reducedMotion)
            graph = Rect(content.x, content.y, content.width, agent?.viewportHeight ?? 384)
        case .deps:
            dependencies?.prepare(
                width: content.width,
                height: min(420, Double(UIRowGraphSamples.dependencies.count) * (coarse ? 44 : 32)),
                rowHeight: coarse ? 44 : 32)
            dependencies?.advance(at: now, visible: visible, reducedMotion: reducedMotion)
            graph = Rect(content.x, content.y, content.width, dependencies?.viewportHeight ?? 384)
        }
        geometry = .init(
            body: body, tabs: tabs, content: content, graph: graph, code: code,
            height: contentHeight)
        prepareCodeTokens(in: code)
        drainGit()
        let panel = detailsSheet(in: viewport) ?? git?.layout?.details
        if var view = git, view.model.showsDetails, let panel, panel.width > 0 {
            let width = max(0, panel.width - 24),
                text =
                    view.model.effectiveComparison == nil && view.model.selectedRow >= 0
                    ? view.model.graph.layout.rows[view.model.selectedRow].node.body : nil
            if let text, !text.isEmpty {
                if gitBody?.source != text || gitBody?.width != width {
                    gitBody = MarkdownRenderer.prepare(markdown: text, width: width)
                }
            } else {
                gitBody = nil
            }
            view.bodyHeightOverride = gitBody?.height
            view.prepareDetails(width: width, height: max(0, panel.height - 40))
            git = view
        } else {
            gitBody = nil
        }
    }
    /// Intrinsic measurement has no time, visibility, popup or dummy-origin
    /// preparation side effects. It may cache source text/row metrics on change.
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width > 0, viewportWidth.isFinite else { return contentHeight }
        if width != measuredWidth || viewportWidth != measuredViewport || tab != measuredTab
            || coarse != measuredCoarse
        {
            measuredWidth = width
            measuredViewport = viewportWidth
            measuredTab = tab
            measuredCoarse = coarse
            descriptionLines = TextTypography.chunks(
                Self.summary, width: width, size: 11, mono: false
            ).map(\.text)
            tabDescriptionLines = TextTypography.chunks(
                tab.description, width: width, size: 12, mono: false
            ).map(\.text)
            tabOffset =
                44 + Double(descriptionLines.count) * 16 + 12
                + (tab == .git || tab == .chat ? (coarse ? 48 : 40) : 0)
            bodyOffset =
                tabOffset + (coarse ? 42 : 36) + 8 + Double(tabDescriptionLines.count) * 18 + 12
        }
        let height: Double
        switch tab {
        case .git: height = git?.measure(width: width, coarse: coarse) ?? 600
        case .chat:
            if let chat, chatSummaryRevision != chat.revision || chatSummaryWidth != width {
                chatSummaryRevision = chat.revision
                chatSummaryWidth = width
                let forks = chat.branches.children.values.filter { $0.count > 1 }.count
                chatSummary =
                    "\(chat.messages.count) messages · \(forks) forks · click a message to continue its branch"
                chatSummaryLines = TextTypography.chunks(
                    chatSummary, width: max(1, width), size: 12, mono: false
                ).map(\.text)
            }
            let bar = coarse ? 48.0 : 40.0
            chatToolbarHeight = width >= 620 ? bar : bar + Double(chatSummaryLines.count) * 18
            height = chatToolbarHeight + 560
        case .ast:
            let codeWidth = viewportWidth >= 768 ? max(1, (width - 12) / 2) : width
            prepareCode(width: codeWidth)
            let hint =
                ast?.mark.map {
                    "\($0.kind) · characters \($0.range.location)–\(NSMaxRange($0.range))"
                        + ($0.label.map { " · " + $0 } ?? "")
                }
                ?? "Hover a row or a word in the code to link them; click a word to select its node."
            let key = "\(codeWidth)|" + hint
            if astHintCache != key {
                astHintCache = key
                astHintLines = TextTypography.chunks(
                    hint, width: max(1, codeWidth), size: 12, mono: false
                ).map(\.text)
            }
            let codeHeight =
                40 + Double(codeLines.count) * 20 + 16 + 8 + Double(max(1, astHintLines.count)) * 18
            height = viewportWidth >= 768 ? max(420, codeHeight) : 432 + codeHeight
        case .agent, .deps: height = min(420, 12 * (coarse ? 44 : 32))
        }
        contentHeight = bodyOffset + height + 20
        return contentHeight
    }
    private mutating func prepareChat(width: Double, at now: Double, visible: Bool, reduced: Bool) {
        guard var chat else { return }
        _ = chat.editGraph(
            {
                $0.prepare(width: width, height: 560, rowHeight: nil, estimateRowHeight: 110)
                $0.advance(at: now, visible: visible, reducedMotion: reduced)
            }, at: now)
        let changed = width != chatPreparedWidth || chat.revision != chatRevision
        if changed {
            chatPreparedWidth = width
            chatRevision = chat.revision
            let bodyWidth = max(1, width - chat.graph.gutterWidth - 12)
            var markdown: [String: MarkdownRenderer.Prepared] = [:],
                tools: [String: [String]] = [:], heights: [String: Double] = [:]
            let rows = Dictionary(
                uniqueKeysWithValues: chat.graph.layout.rows.map { ($0.node.id, $0) })
            for message in chat.messages {
                if chat.collapsed(message.id) {
                    heights[message.id] = 32
                    continue
                }
                if markdown[message.text] == nil {
                    markdown[message.text] = MarkdownRenderer.prepare(
                        markdown: message.text, width: bodyWidth)
                }
                var toolHeight = 0.0
                for (index, part) in message.parts.enumerated() {
                    if case .tool(let name, let arguments, let result) = part {
                        let key = message.id + ".\(index)"
                        if openTools.contains(key) {
                            let lines = TextTypography.chunks(
                                "Arguments\n" + arguments + "\nResult\n" + result,
                                width: max(1, bodyWidth - 16), size: 11, mono: true
                            ).map(\.text)
                            tools[key] = lines
                            toolHeight += 32 + Double(lines.count) * 16 + 16
                        } else {
                            toolHeight += 32
                        }
                        _ = name
                    }
                }
                let row = rows[message.id],
                    footer = Self.chatFooterLayout(
                        contentWidth: width - chat.graph.gutterWidth, role: message.role,
                        parentCount: row?.parents.count ?? 0,
                        siblingCount: row?.node.siblings.count ?? 1)
                heights[message.id] =
                    16 + 22 + (markdown[message.text]?.height ?? 20) + toolHeight + footer.height
                    + 6
            }
            chatMarkdown = markdown
            chatToolLines = tools
            chatHeights = heights
            _ = chat.editGraph({ $0.measureRows(heights) }, at: now)
            let forks = chat.branches.children.values.filter { $0.count > 1 }.count
            chatSummary =
                "\(chat.messages.count) messages · \(forks) forks · click a message to continue its branch"
        }
        self.chat = chat
    }
    private mutating func prepareCode(width: Double) {
        guard width != astPreparedWidth, width > 0 else { return }
        astPreparedWidth = width
        var highlighter = SourceHighlighter(path: "discount.ts"), result: [CodeLine] = [], start = 0
        for line in UIRowGraphSamples.ast.components(separatedBy: "\n") {
            let highlighted = highlighter.highlight(line),
                chunks = TextTypography.chunks(
                    line, width: max(1, width - 32), size: 12, mono: true)
            var segments: [(NSRange, StyledTextRun)] = [], at = 0
            for run in highlighted {
                segments.append((NSRange(location: at, length: run.text.utf16.count), run))
                at += run.text.utf16.count
            }
            for chunk in chunks {
                let chunkRange = NSRange(location: chunk.start, length: chunk.text.utf16.count),
                    runs: [StyledTextRun] = segments.compactMap { range, run in
                        let overlap = NSIntersectionRange(range, chunkRange)
                        guard overlap.length > 0 else { return nil }
                        return .init(
                            (line as NSString).substring(with: overlap), run.ink, style: run.style)
                    }
                let
                    ct = CTLineCreateWithAttributedString(
                        TextTypography.attributed(runs, size: 12, mono: true)),
                    offsets = (0...chunk.text.utf16.count).map {
                        Double(CTLineGetOffsetForStringIndex(ct, $0, nil))
                    }
                result.append(
                    .init(
                        range: NSRange(
                            location: start + chunk.start, length: chunk.text.utf16.count),
                        runs: runs, offsets: offsets, text: chunk.text))
            }
            start += line.utf16.count + 1
        }
        codeLines = result
    }
    private static let codeTokenPattern = try! NSRegularExpression(
        pattern: #"[A-Za-z_$][\w$]*|\d+(?:\.\d+)?|[^\w\s]"#)
    private mutating func prepareCodeTokens(in bounds: Rect) {
        guard tab == .ast else {
            codeTokens = []
            return
        }
        var result: [CodeToken] = []
        for (index, line) in codeLines.enumerated() {
            let length = line.text.utf16.count
            for match in Self.codeTokenPattern.matches(
                in: line.text, range: NSRange(location: 0, length: length))
            {
                let start = match.range.location, end = NSMaxRange(match.range)
                result.append(
                    .init(
                        range: NSRange(location: line.range.location + start, length: end - start),
                        rect: Rect(
                            bounds.x + 16 + line.offsets[start], bounds.y + 40 + Double(index) * 20,
                            max(1, line.offsets[end] - line.offsets[start]), 20)))
            }
        }
        codeTokens = result
    }
    public func detailsSheet(in viewport: Rect) -> Rect? {
        guard tab == .git, let git, git.model.showsDetails, git.layout?.details.width == 0 else {
            return nil
        }
        let h = min(680, max(0, viewport.height - 24))
        return Rect(viewport.x, viewport.y + viewport.height - h, viewport.width, h)
    }
    /// Untransformed geometry; the native host applies navigation.panelY and
    /// panelOpacity once, matching the command-only panel transform.
    public var searchEditor: Rect? { git?.searchEditor() }
    public var searchText: String { git?.searchText ?? "" }
    public mutating func setSearch(_ query: String) { git?.model.setQuery(query) }
    public mutating func searchKey(
        _ key: UIGitGraph.SearchKey, shift: Bool = false, isComposing: Bool = false
    ) {
        git?.model.searchKey(key, shift: shift, isComposing: isComposing)
        drainGit()
    }
    public mutating func setBranches(_ values: [String], at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        git?.model.setBranches(values, at: now)
        drainGit()
    }
    public mutating func context(_ action: UIGitGraph.ContextAction, hash: String) {
        git?.model.context(action, hash: hash)
        drainGit()
    }
    public func contextItems(hash: String) -> [UIGitGraph.ContextItem] {
        git?.model.contextItems(hash: hash) ?? []
    }
    public mutating func reportCopy(hash: String, success: Bool, at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        git?.model.reportCopy(hash: hash, success: success, at: now)
        drainGit()
    }
    public mutating func reportDiffCopy(success: Bool, at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        git?.reportDiffCopy(success: success, at: now)
    }
    public mutating func reportTextCopy(id: String, success: Bool, at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        copiedTextID = success ? id : nil
        copiedTextUntil = success ? now + 1.5 : nil
        if id == "graphs.git.diff.copy" { git?.reportDiffCopy(success: success, at: now) }
        effects.append(.announce(success ? "Copied" : "Couldn’t copy"))
    }
    public mutating func reportDetail(
        _ request: UIGitGraph.Request, result: Result<[UIGitFileChange], UIGitGraph.Failure>,
        at now: Double
    ) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        _ = git?.model.complete(request, result: result, at: now)
    }
    public mutating func hover(_ value: String?) {
        if let view = git {
            git?.model.hover(value.flatMap { view.model.graph.rowIndex(for: $0, id: "graphs.git") })
        }
        if var chat {
            let row = value.flatMap { chat.graph.rowIndex(for: $0, id: "graphs.chat") }
            _ = chat.editGraph({ $0.hover(row) }, at: lastTime)
            self.chat = chat
        }
        if let ast {
            if let value, let row = ast.graph.rowIndex(for: value, id: "graphs.ast") {
                self.ast?.hoverRow(ast.graph.layout.rows[row].node.id)
            } else if let value, value.hasPrefix("graphs.ast.code."),
                let index = Int(value.dropFirst("graphs.ast.code.".count)),
                codeTokens.indices.contains(index)
            {
                let token = codeTokens[index]
                self.ast?.hoverCode(start: token.range.location, end: NSMaxRange(token.range))
            } else {
                self.ast?.hoverRow(nil)
                self.ast?.hoverCode(start: -1, end: 0)
            }
        }
        if let graph = agent {
            agent?.hover(value.flatMap { graph.rowIndex(for: $0, id: "graphs.agent") })
        }
        if let graph = dependencies {
            dependencies?.hover(value.flatMap { graph.rowIndex(for: $0, id: "graphs.deps") })
        }
    }
    @discardableResult public mutating func activate(
        _ value: String, at now: Double, shift: Bool = false
    ) -> Bool {
        guard now.isFinite, now >= lastTime else { return false }
        lastTime = now
        if value.hasPrefix(Self.id + ".tab."),
            let tab = Tab(rawValue: String(value.dropFirst((Self.id + ".tab.").count)))
        {
            select(tab, at: now)
            return true
        }
        if value == Self.id + ".big" {
            setBig(tab == .git ? !gitBig : !chatBig, at: now)
            return true
        }
        if value == Self.id + ".push" {
            push(at: now)
            return true
        }
        if value == "graphs.git.sheet" { return true }
        if git?.activate(value, at: now, shift: shift) == true {
            drainGit()
            return true
        }
        if value == "graphs.git.diff.copy", let text = git?.diff?.after {
            effects.append(.copyText(id: value, text: text))
            return true
        }
        if value == "graphs.ast.copy" {
            effects.append(.copyText(id: value, text: UIRowGraphSamples.ast))
            return true
        }
        if value == "graphs.chat.collapse", var chat {
            chat.setCollapseOthers(!chat.collapseOthers)
            self.chat = chat
            return true
        }
        if var chat {
            if let row = chat.graph.rowIndex(for: value, id: "graphs.chat") {
                chat.continueBranch(chat.graph.layout.rows[row].node.id, at: now)
                self.chat = chat
                return true
            }
            for row in chat.graph.renderedIndices() {
                let message = chat.graph.layout.rows[row].node.message,
                    p = "graphs.chat." + message.id + "."
                if value == p + "previous" || value == p + "next" {
                    chat.switchSibling(
                        of: message.id, direction: value == p + "previous" ? -1 : 1, at: now)
                    self.chat = chat
                    return true
                }
                if value == p + "copy" {
                    effects.append(.copyText(id: value, text: message.text))
                    return true
                }
                if value == p + "fork" {
                    forks += 1
                    let id = message.id + "-fork\(forks)",
                        text =
                            message.role == "user"
                            ? (message.text.hasSuffix(".")
                                ? String(message.text.dropLast()) : message.text)
                                + ", but keep it cheap."
                            : "Another take (\(forks)): fewer stops, more time in each place, and lunch somewhere with a view.",
                        next = UIChatBranchMessage(id: id, role: message.role, text: text),
                        reply: UIChatBranchMessage? =
                            message.role == "user"
                            ? .init(
                                id: id + "-reply", role: "assistant",
                                text:
                                    "Budget version: the same route on foot and by tram, lunch at a *tasca* (about €12), and the free-entry Sunday mornings at the national museums.",
                                parentID: id) : nil
                    chat.fork(of: message.id, message: next, reply: reply, at: now)
                    self.chat = chat
                    return true
                }
                if value.hasPrefix(p + "tool.") {
                    let key = message.id + "." + String(value.dropFirst((p + "tool.").count))
                    if !openTools.insert(key).inserted { openTools.remove(key) }
                    chatRevision = -1
                    return true
                }
            }
        }
        if let ast, let row = ast.graph.rowIndex(for: value, id: "graphs.ast") {
            _ = self.ast?.editGraph { $0.activate(row) }
            return true
        }
        if value.hasPrefix("graphs.ast.code."),
            let index = Int(value.dropFirst("graphs.ast.code.".count)),
            codeTokens.indices.contains(index)
        {
            let token = codeTokens[index]
            ast?.clickCode(start: token.range.location, end: NSMaxRange(token.range))
            return true
        }
        if let row = agent?.rowIndex(for: value, id: "graphs.agent") {
            agent?.activate(row)
            return true
        }
        if let row = dependencies?.rowIndex(for: value, id: "graphs.deps") {
            dependencies?.activate(row)
            return true
        }
        return false
    }
    public mutating func focusNavigationTarget(_ value: String, at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        if value.hasPrefix(Self.id + ".tab.") {
            navigation.focus(String(value.dropFirst((Self.id + ".tab.").count)))
            navigation.revealFocused(at: now)
            return
        }
        git?.model.focus(value.hasPrefix("graphs.git.row."))
        if value.hasPrefix("graphs.git.row."), let active = git?.model.graph.active {
            git?.model.goTo(active, focus: false, align: .automatic)
        }
        if var chat {
            _ = chat.editGraph(
                {
                    $0.focus(value.hasPrefix("graphs.chat.row."))
                    if value.hasPrefix("graphs.chat.row.") { $0.revealRow($0.active) }
                }, at: now)
            self.chat = chat
        }
        _ = ast?.editGraph {
            $0.focus(value.hasPrefix("graphs.ast.row."))
            if value.hasPrefix("graphs.ast.row.") { $0.revealRow($0.active) }
        }
        agent?.focus(value.hasPrefix("graphs.agent.row."))
        if value.hasPrefix("graphs.agent.row."), let active = agent?.active {
            agent?.revealRow(active)
        }
        dependencies?.focus(value.hasPrefix("graphs.deps.row."))
        if value.hasPrefix("graphs.deps.row."), let active = dependencies?.active {
            dependencies?.revealRow(active)
        }
    }
    @discardableResult public mutating func key(
        _ key: UILaneGraph<UIGitCommit>.Key, shift: Bool = false,
        modifiers: UICompositeModifiers = [], isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard !isEditing, !isComposing, !modifiers.reservesNavigation else { return false }
        switch tab {
        case .git:
            let handled = git?.model.key(key, shift: shift, modifiers: modifiers) ?? false
            drainGit()
            return handled
        case .chat:
            guard var chat else { return false }
            let mapped = Self.chatKey(key)
            var handled = false
            let incoming = chat.editGraph(
                { handled = $0.key(mapped, shift: shift, modifiers: modifiers) }, at: lastTime)
            self.chat = chat
            for effect in incoming {
                if case .focusRow(let id) = effect {
                    effects.append(.focusRow("graphs.chat.row." + id))
                }
            }
            return handled
        case .ast:
            var handled = false
            let incoming =
                ast?.editGraph {
                    handled = $0.key(Self.astKey(key), shift: shift, modifiers: modifiers)
                } ?? []
            for effect in incoming {
                if case .focusRow(let id) = effect {
                    effects.append(.focusRow("graphs.ast.row." + id))
                }
            }
            return handled
        case .agent:
            return agent?.key(Self.agentKey(key), shift: shift, modifiers: modifiers) ?? false
        case .deps:
            return dependencies?.key(Self.dependencyKey(key), shift: shift, modifiers: modifiers)
                ?? false
        }
    }
    @discardableResult public mutating func shortcut(
        _ character: String, shift: Bool = false, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard tab == .git, !isEditing, !isComposing, !modifiers.reservesNavigation else {
            return false
        }
        let handled = git?.model.shortcut(character, shift: shift) ?? false
        drainGit()
        return handled
    }
    private static func chatKey(_ k: UILaneGraph<UIGitCommit>.Key)
        -> UILaneGraph<UIChatBranchNode>.Key
    { mapKey(k) }
    private static func astKey(_ k: UILaneGraph<UIGitCommit>.Key) -> UILaneGraph<UIAstLaneNode>.Key
    { mapKey(k) }
    private static func agentKey(_ k: UILaneGraph<UIGitCommit>.Key)
        -> UILaneGraph<UIAgentLaneStep>.Key
    { mapKey(k) }
    private static func dependencyKey(_ k: UILaneGraph<UIGitCommit>.Key)
        -> UILaneGraph<UIDependencyLanePackage>.Key
    { mapKey(k) }
    private static func mapKey<N: UILaneNode>(_ k: UILaneGraph<UIGitCommit>.Key)
        -> UILaneGraph<N>.Key
    {
        switch k {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .home: .home
        case .end: .end
        case .pageUp: .pageUp
        case .pageDown: .pageDown
        case .enter: .enter
        case .escape: .escape
        case .contextMenu: .contextMenu
        case .tab: .tab
        }
    }
    @discardableResult public mutating func scroll(
        by delta: Double, horizontal: Double = 0, at point: (Double, Double)
    ) -> Bool {
        guard let geometry else { return false }
        if tab == .git, let panel = git?.layout?.details, panel.width > 0,
            panel.contains(point.0, point.1)
        {
            return git?.scrollDetails(by: delta, viewportHeight: max(0, panel.height - 40)) ?? false
        }
        guard geometry.graph.contains(point.0, point.1) else { return false }
        switch tab {
        case .git: return git?.model.scroll(by: delta, horizontal: horizontal) ?? false
        case .chat:
            guard var chat else { return false }
            var changed = false
            _ = chat.editGraph(
                { changed = $0.scroll(by: delta, horizontal: horizontal) }, at: lastTime)
            self.chat = chat
            return changed
        case .ast:
            var changed = false
            _ = ast?.editGraph { changed = $0.scroll(by: delta, horizontal: horizontal) }
            return changed
        case .agent: return agent?.scroll(by: delta, horizontal: horizontal) ?? false
        case .deps: return dependencies?.scroll(by: delta, horizontal: horizontal) ?? false
        }
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        var result = hits.filter { !$0.value.hasPrefix("graphs.git.copy.") }
        if let graph = git?.model.graph {
            result = graph.navigationCandidates(result, id: "graphs.git")
        }
        if let graph = chat?.graph {
            result = graph.navigationCandidates(result, id: "graphs.chat")
        }
        if let graph = ast?.graph { result = graph.navigationCandidates(result, id: "graphs.ast") }
        if let graph = agent { result = graph.navigationCandidates(result, id: "graphs.agent") }
        if let graph = dependencies {
            result = graph.navigationCandidates(result, id: "graphs.deps")
        }
        return result.compactMap { original in
            if original.value.hasPrefix(Self.id + ".tab.") {
                guard original.value == Self.id + ".tab." + (navigation.tabStopID ?? "") else {
                    return nil
                }
                var copy = original
                copy.accessibilityRole = .button
                copy.accessibilityOnly = false
                return copy
            }
            return original
        }
    }
    /// True page geometry for the host's outer reveal, independent of the
    /// clipped/zero-sized raw pointer record. Call after focusNavigationTarget.
    public func navigationRect(for value: String) -> Rect? {
        guard let geometry else { return nil }
        if value.hasPrefix(Self.id + ".tab."),
            let index = Tab.allCases.firstIndex(where: {
                $0.rawValue == String(value.dropFirst((Self.id + ".tab.").count))
            })
        {
            return UITabStripLayout(
                scrolling: geometry.tabs, count: Tab.allCases.count, preferredExtent: tabExtent,
                scroll: navigation.scrollOffset
            ).row(index)
        }
        if let graph = git?.model.graph, let index = graph.rowIndex(for: value, id: "graphs.git") {
            return graph.rowRect(index, in: geometry.graph)
        }
        if let graph = chat?.graph, let index = graph.rowIndex(for: value, id: "graphs.chat") {
            return graph.rowRect(index, in: geometry.graph)
        }
        if let graph = ast?.graph, let index = graph.rowIndex(for: value, id: "graphs.ast") {
            return graph.rowRect(index, in: geometry.graph)
        }
        if let graph = agent, let index = graph.rowIndex(for: value, id: "graphs.agent") {
            return graph.rowRect(index, in: geometry.graph)
        }
        if let graph = dependencies, let index = graph.rowIndex(for: value, id: "graphs.deps") {
            return graph.rowRect(index, in: geometry.graph)
        }
        return nil
    }
    private static func bytes(_ value: Int) -> String {
        if value >= 1_000_000 { return String(format: "%.1f MB", Double(value) / 1_000_000) }
        return String(format: "%.0f kB", Double(value) / 1000)
    }
}

public extension UILibraryRowGraphsState {
    func draw(
        nativeSearch: Bool = false, focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        guard let g = geometry else { return }
        let body = g.body
        list.text("Graphs as rows", body.x, body.y + 12, body.width, size: 14)
        var y = body.y + 36
        for line in descriptionLines {
            list.text(line, body.x, y, body.width, size: 11, ink: .muted)
            y += 16
        }
        if tab == .git || tab == .chat {
            let h = coarse ? 40.0 : 32.0, actionsY = body.y + tabOffset - h - 8
            UIControls.toggle(
                tab == .git ? "50k commits" : "2k messages", on: tab == .git ? gitBig : chatBig,
                in: Rect(body.x, actionsY, min(body.width, 140), h), action: .choose,
                value: Self.id + ".big", into: &list)
            if tab == .git {
                UIControls.button(
                    "Push a commit",
                    in: Rect(body.x + 148, actionsY, max(0, min(140, body.width - 148)), h),
                    icon: .add, action: .choose, value: Self.id + ".push", into: &list)
            }
        }
        let strip = UITabStripLayout(
            scrolling: g.tabs, count: Tab.allCases.count, preferredExtent: tabExtent,
            scroll: navigation.scrollOffset)
        UITabs.drawAdvanced(
            Tab.allCases.map { UITab($0.rawValue, $0.title, closable: false) },
            navigation: navigation, layout: strip, id: Self.id, label: "Graph examples",
            hoveredID: hovered.flatMap { value in
                value.hasPrefix(Self.id + ".tab.")
                    ? String(value.dropFirst((Self.id + ".tab.").count)) : nil
            }, focusedID: navigation.focusedID, into: &list)
        y = g.tabs.y + g.tabs.height + 8
        for line in tabDescriptionLines {
            list.text(line, body.x, y, body.width, size: 12, ink: .muted)
            y += 18
        }
        let start = list.commands.count, hitStart = list.hits.count
        switch tab {
        case .git:
            git?.draw(
                nativeSearch: nativeSearch, focused: focused, hovered: hovered,
                renderBody: { rect, out in
                    if let gitBody {
                        MarkdownRenderer().draw(
                            prepared: gitBody, in: rect, scroll: 0,
                            namespace: "graphs.git.body", into: &out)
                    }
                }, into: &list)
        case .chat: drawChat(in: g, focused: focused, hovered: hovered, into: &list)
        case .ast: drawAst(in: g, focused: focused, into: &list)
        case .agent: drawAgent(in: g.graph, into: &list)
        case .deps: drawDependencies(in: g.graph, into: &list)
        }
        if navigation.panelOpacity < 1 || navigation.panelY != 0 {
            var part = DrawingList<HitAction>(width: list.width, height: list.height)
            part.commands = Array(list.commands.dropFirst(start))
            part.hits = Array(list.hits.dropFirst(hitStart))
            list.commands.removeSubrange(start..<list.commands.count)
            list.hits.removeSubrange(hitStart..<list.hits.count)
            UIFeedbackDrawing.append(
                part, dy: navigation.panelY, opacity: navigation.panelOpacity,
                clip: Rect(body.x, body.y, body.width, contentHeight), into: &list)
        }
    }
    /// Must be drawn at page level after every card clip. Root supplies modal
    /// shielding/focus policy and branch/context native menu adapters.
    func drawOverlays(viewport: Rect, focused: String? = nil, into list: inout DisplayList) {
        guard let sheet = detailsSheet(in: viewport), let git else { return }
        list.fill(viewport, .background.opacity(0.45))
        list.hits.append(
            HitRegion(
                viewport, .choose, "graphs.git.close", accessibilityLabel: "Close commit details",
                accessibilityHidden: true))
        list.hits.append(
            HitRegion(
                sheet, .choose, "graphs.git.sheet", accessibilityLabel: nil,
                accessibilityHidden: true))
        list.commands.append(.backdrop(sheet, 12, 1))
        list.commands.append(.rounded(sheet, 12, .panel))
        git.drawDetails(
            in: sheet, focused: focused,
            renderBody: { rect, out in
                if let gitBody {
                    MarkdownRenderer().draw(
                        prepared: gitBody, in: rect, scroll: 0, namespace: "graphs.git.body",
                        into: &out)
                }
            }, into: &list)
    }
    private func drawChat(
        in g: Geometry, focused: String?, hovered: String?, into list: inout DisplayList
    ) {
        guard let chat else { return }
        let toggle = Rect(g.content.x, g.content.y, min(g.content.width, 206), coarse ? 40 : 32)
        UIControls.toggle(
            "Collapse other branches", on: chat.collapseOthers, in: toggle, action: .choose,
            value: "graphs.chat.collapse", into: &list)
        if g.content.width >= 620 {
            list.text(
                chatSummary, g.content.x + 218, g.content.y + 9, g.content.width - 218, size: 12,
                ink: .muted)
        } else {
            for (index, line) in chatSummaryLines.enumerated() {
                list.text(
                    line, g.content.x, g.content.y + (coarse ? 48 : 40) + Double(index) * 18,
                    g.content.width, size: 12, ink: .muted)
            }
        }
        list.commands.append(.roundedStroke(g.graph, 8, 1, .line))
        chat.graph.draw(
            id: "graphs.chat", label: "Conversation branches", in: g.graph, nodeY: 18,
            emphasis: { $0.node.id == chat.leaf },
            rowLabel: { $0.node.message.role + ": " + $0.node.message.text },
            renderRow: { row, _, rect, out in
                let m = row.node.message, on = chat.branches.active.contains(m.id),
                    prefix = "graphs.chat." + m.id + "."
                if chat.collapsed(m.id) {
                    out.text(
                        (m.role == "user" ? "You" : "Assistant") + "  "
                            + String(m.text.split(separator: "\n").first ?? "tool"), rect.x,
                        rect.y + 8, max(0, rect.width - 12), size: 12, ink: .muted)
                    return
                }
                let first = out.commands.count, firstHit = out.hits.count
                var y = rect.y + 8
                out.text(
                    m.role == "user" ? "You" : "Assistant", rect.x, y, max(0, rect.width - 12),
                    size: 12, ink: .muted)
                y += 22
                for (index, part) in m.parts.enumerated() {
                    if case .tool(let name, _, _) = part {
                        let key = m.id + ".\(index)"
                        UIControls.button(
                            (openTools.contains(key) ? "▾ " : "▸ ") + name + " · Done",
                            in: Rect(rect.x, y, max(0, rect.width - 12), 28), variant: .secondary,
                            icon: .check, action: .choose, value: prefix + "tool.\(index)",
                            accessibilityLabel: "Toggle tool result " + name, into: &out)
                        y += 32
                        if let lines = chatToolLines[key], openTools.contains(key) {
                            let panel = Rect(
                                rect.x, y, max(0, rect.width - 12), Double(lines.count) * 16 + 16)
                            out.commands.append(.rounded(panel, 6, .raised))
                            for line in lines {
                                out.text(
                                    line, rect.x + 8, y + 8, max(0, panel.width - 16), size: 11,
                                    ink: .muted, mono: true)
                                y += 16
                            }
                            y += 16
                        }
                    }
                }
                if let prepared = chatMarkdown[m.text] {
                    MarkdownRenderer().draw(
                        prepared: prepared,
                        in: Rect(rect.x, y, max(0, rect.width - 12), prepared.height), scroll: 0,
                        namespace: "graphs.chat.message." + m.id, into: &out)
                    y += prepared.height
                }
                y += 6
                var x = rect.x
                if row.parents.count > 1 {
                    UIControls.badge(
                        "Combines \(row.parents.count) branches", tone: .information,
                        in: Rect(x, y, min(154, rect.width), 24), into: &out)
                    x += 160
                }
                let siblings = row.node.siblings
                if siblings.count > 1, let at = siblings.firstIndex(of: m.id) {
                    UIControls.button(
                        "‹", in: Rect(x, y, 24, 24), variant: .ghost,
                        state: at == 0 ? .disabled : .normal, action: .choose,
                        value: prefix + "previous", accessibilityLabel: "Previous branch",
                        into: &out)
                    if at == 0 {
                        var disabled = HitRegion(
                            Rect(x, y, 24, 24), .choose, prefix + "previous",
                            accessibilityLabel: "Previous branch", accessibilityRole: .button)
                        disabled.accessibilityEnabled = false
                        out.hits.append(disabled)
                    }
                    x += 24
                    out.commands.append(
                        .centerText(
                            Rect(x, y, 44, 24), "\(at+1) / \(siblings.count)", 11, .muted, false))
                    x += 44
                    UIControls.button(
                        "›", in: Rect(x, y, 24, 24), variant: .ghost,
                        state: at == siblings.count - 1 ? .disabled : .normal, action: .choose,
                        value: prefix + "next", accessibilityLabel: "Next branch", into: &out)
                    if at == siblings.count - 1 {
                        var disabled = HitRegion(
                            Rect(x, y, 24, 24), .choose, prefix + "next",
                            accessibilityLabel: "Next branch", accessibilityRole: .button)
                        disabled.accessibilityEnabled = false
                        out.hits.append(disabled)
                    }
                    x += 28
                }
                let
                    footer = Self.chatFooterLayout(
                        contentWidth: rect.width, role: m.role, parentCount: row.parents.count,
                        siblingCount: siblings.count), buttonsY = y + footer.actionsOffset
                if m.role != "user" {
                    UIControls.button(
                        "", in: Rect(max(rect.x, rect.x + rect.width - 64), buttonsY, 24, 24),
                        variant: .ghost, icon: copiedTextID == prefix + "copy" ? .check : .copy,
                        action: .choose, value: prefix + "copy", accessibilityLabel: "Copy message",
                        into: &out)
                }
                UIControls.button(
                    "", in: Rect(max(rect.x, rect.x + rect.width - 36), buttonsY, 24, 24),
                    variant: .ghost, icon: m.role == "user" ? .edit : .refresh, action: .choose,
                    value: prefix + "fork",
                    accessibilityLabel: m.role == "user"
                        ? "Edit (new branch)" : "Regenerate (new branch)", into: &out)
                if !on {
                    Self.applyOpacity(
                        0.6, commandStart: first, hitStart: firstHit, in: &out, clip: g.graph)
                }
            }, into: &list)
    }
    private func drawAst(in g: Geometry, focused: String?, into list: inout DisplayList) {
        guard let ast else { return }
        list.commands.append(.roundedStroke(g.graph, 8, 1, .line))
        ast.graph.draw(
            id: "graphs.ast", label: "Syntax tree", in: g.graph,
            rowLabel: { $0.node.ast.kind + ($0.node.ast.label.map { " " + $0 } ?? "") },
            renderRow: { row, _, rect, out in
                let n = row.node.ast,
                    ink: Ink =
                        [
                            "VariableDeclaration", "IfStatement", "ExpressionStatement",
                            "ReturnStatement",
                        ].contains(n.kind)
                        ? .accent
                        : (["NumericLiteral", "StringLiteral"].contains(n.kind)
                            ? .success : (n.kind == "Identifier" ? .muted : .text))
                let widths = astTextWidths[n.id] ?? (kind: 120.0, label: 40.0),
                    y = rect.y + (rect.height - 18) / 2
                out.text(n.kind, rect.x, y, widths.kind, size: 12, ink: ink, mono: true)
                var x = rect.x + widths.kind + 8
                if let label = n.label {
                    out.commands.append(
                        .rounded(Rect(x, y - 1, widths.label, 20), 10, .muted.opacity(0.1)))
                    out.commands.append(
                        .centerText(Rect(x, y - 1, widths.label, 20), label, 11, .muted, true))
                    x += widths.label + 8
                }
                if !n.children.isEmpty {
                    out.text(
                        astSlice[n.id] ?? "", x, y, max(0, rect.x + rect.width - x - 12), size: 12,
                        ink: .muted, mono: true)
                }
            }, into: &list)
        let code = Rect(g.code.x, g.code.y, g.code.width, 40 + Double(codeLines.count) * 20 + 16)
        list.commands.append(.rounded(code, 8, .panel))
        list.commands.append(.roundedStroke(code, 8, 1, .line))
        list.text(
            "discount.ts", code.x + 12, code.y + 12, max(0, code.width - 50), size: 12, ink: .muted,
            mono: true)
        UIControls.button(
            "", in: Rect(code.x + max(0, code.width - 36), code.y + 4, 28, 28), variant: .ghost,
            icon: copiedTextID == "graphs.ast.copy" ? .check : .copy, action: .choose,
            value: "graphs.ast.copy", accessibilityLabel: "Copy discount.ts", into: &list)
        for (index, line) in codeLines.enumerated() {
            let r = Rect(code.x + 16, code.y + 40 + Double(index) * 20, max(0, code.width - 32), 20)
            if let mark = ast.mark {
                let range = NSIntersectionRange(line.range, mark.range)
                if range.length > 0 {
                    let a = range.location - line.range.location,
                        b = NSMaxRange(range) - line.range.location, x = r.x + line.offsets[a],
                        end = r.x + line.offsets[b], y = r.y + 17
                    if mark.wavy {
                        var x0 = x
                        while x0 < end {
                            let x1 = min(end, x0 + 3), x2 = min(end, x1 + 3)
                            list.commands.append(.line(x0, y, x1, y + 1.5, 1, mark.ink))
                            list.commands.append(.line(x1, y + 1.5, x2, y, 1, mark.ink))
                            x0 = x2
                        }
                    } else {
                        list.commands.append(.line(x, y, end, y, 1.5, mark.ink))
                    }
                }
            }
            list.commands.append(.styledText(r, line.runs, 12, true))
        }
        for (index, token) in codeTokens.enumerated() {
            var hit = HitRegion(
                token.rect, .choose, "graphs.ast.code.\(index)", accessibilityLabel: nil,
                accessibilityHidden: true)
            hit.keyboardID = "graphs.ast.code"
            list.hits.append(hit)
        }
        for (index, line) in astHintLines.enumerated() {
            list.text(
                line, code.x, code.y + code.height + 8 + Double(index) * 18, code.width, size: 12,
                ink: .muted)
        }
    }
    private func drawAgent(in bounds: Rect, into list: inout DisplayList) {
        guard let agent else { return }
        let narrow = (geometry?.body.width ?? 0) < 640
        list.commands.append(.roundedStroke(bounds, 8, 1, .line))
        agent.draw(
            id: "graphs.agent", label: "Agent run", in: bounds,
            rowLabel: { $0.node.name + ", " + $0.node.status.rawValue },
            renderRow: { row, _, rect, out in
                let step = row.node, cy = rect.y + (rect.height - 16) / 2,
                    icon: IconName =
                        step.status == .done
                        ? .check
                        : (step.status == .failed
                            ? .warning : (step.status == .active ? .spinner : .clock)),
                    ink: Ink =
                        step.status == .done
                        ? .success : (step.status == .failed ? .danger : .muted)
                out.commands.append(
                    .rotatedIcon(
                        Rect(rect.x, cy, 16, 16), icon, ink,
                        step.status == .active && !reducedMotion ? lastTime * 4 : 0))
                let trailing = 88.0,
                    badges =
                        (step.note == nil ? 0.0 : 78) + (!narrow && row.parents.count > 1 ? 84 : 0)
                        + (!narrow && step.tool != nil ? 90 : 0),
                    room = max(0, rect.width - 24 - trailing - badges),
                    nameWidth = min(room, agentNameWidths[step.id] ?? room)
                out.text(
                    step.name, rect.x + 24, rect.y + (rect.height - 18) / 2, nameWidth, size: 13,
                    ink: step.status == .pending ? .muted : .text)
                var x = rect.x + 24 + nameWidth + 8
                if !narrow {
                    if row.parents.count > 1 {
                        UIControls.badge(
                            "waits for \(row.parents.count)", in: Rect(x, cy - 2, 78, 20),
                            into: &out)
                        x += 84
                    }
                    if let tool = step.tool {
                        UIControls.badge(tool, in: Rect(x, cy - 2, 84, 20), into: &out)
                        x += 90
                    }
                }
                if let note = step.note {
                    let width = 70.0
                    UIControls.badge(
                        note, tone: step.status == .failed ? .danger : .success,
                        in: Rect(
                            max(rect.x + 24, rect.x + rect.width - trailing - width - 8), cy - 2,
                            width, 20), into: &out)
                }
                out.commands.append(
                    .rightText(
                        Rect(
                            rect.x + max(0, rect.width - trailing), rect.y + (rect.height - 18) / 2,
                            trailing - 12, 18), agentLabels[step.id] ?? "—", 12, .muted, false))
            }, into: &list)
    }
    private func drawDependencies(in bounds: Rect, into list: inout DisplayList) {
        guard let graph = dependencies else { return }
        list.commands.append(.roundedStroke(bounds, 8, 1, .line))
        graph.draw(
            id: "graphs.deps", label: "Dependencies", in: bounds,
            rowLabel: { $0.node.name + " " + $0.node.version },
            renderRow: { row, _, rect, out in
                let p = row.node, sizeWidth = 80.0, badge = row.children.count > 1 ? 80.0 : 0
                out.commands.append(
                    .styledText(
                        Rect(
                            rect.x, rect.y + (rect.height - 18) / 2,
                            max(0, rect.width - sizeWidth - badge - 12), 18),
                        [.init(p.name, .text), .init("@" + p.version, .muted)], 12, true))
                if row.children.count > 1 {
                    UIControls.badge(
                        "used by \(row.children.count)", tone: .information,
                        in: Rect(
                            rect.x + max(0, rect.width - sizeWidth - badge - 8),
                            rect.y + (rect.height - 20) / 2, badge, 20), into: &out)
                }
                out.commands.append(
                    .rightText(
                        Rect(
                            rect.x + max(0, rect.width - sizeWidth),
                            rect.y + (rect.height - 18) / 2, sizeWidth - 12, 18),
                        dependencyLabels[p.id] ?? "", 12, .muted, false))
            }, into: &list)
    }
    private static func applyOpacity(
        _ opacity: Double, commandStart: Int, hitStart: Int, in list: inout DisplayList, clip: Rect
    ) {
        var part = DrawingList<HitAction>(width: list.width, height: list.height)
        part.commands = Array(list.commands.dropFirst(commandStart))
        part.hits = Array(list.hits.dropFirst(hitStart))
        list.commands.removeSubrange(commandStart..<list.commands.count)
        list.hits.removeSubrange(hitStart..<list.hits.count)
        UIFeedbackDrawing.append(part, opacity: opacity, clip: clip, into: &list)
    }
}
