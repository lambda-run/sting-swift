import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Metal
@testable import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private struct ContainerRenderFailure: Error { let message: String }
    @MainActor static func renderContainerPorts(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let poses = [
            "split-default", "split-drag", "split-collapsed", "split-reset", "tree-default",
            "tree-expanded", "tree-end", "tree-scroll", "accordion-default", "accordion-returns",
            "accordion-retained", "accordion-motion",
        ]
        var evidence: [[String: Any]] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280] {
                for pose in poses {
                    if theme == .glass, !pose.hasSuffix("default") { continue }
                    let index = pose.hasPrefix("split") ? 159 : pose.hasPrefix("tree") ? 160 : 161
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    state.navigationSelected = "c\(index)"
                    let full = UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40,
                        column =
                            (UILibrary.contentWidth(width) - UILibrary.inset * 2 - Double(
                                UILibrary.columns(width: width) - 1) * UILibrary.cardGap)
                            / Double(UILibrary.columns(width: width)) - 40
                    var time = 0.0, height = 1100.0, scroll = 0.0
                    func prepare() {
                        state.containerPorts.measure(
                            .init(
                                fullWidth: full,
                                columnWidth: column,
                                viewport: Rect(0, 0, width, height),
                                at: time))
                        height = max(
                            1100,
                            ceil(
                                (state.containerPorts.heights[index] ?? 400) + UILibrary.contentTop
                                    + 40))
                        scroll = UILibrary.withComponentHeights(state: state) {
                            UILibrary.navigationScrollTarget(index, width: width, height: height)
                        }
                        let bodies = UILibrary.withComponentHeights(state: state) {
                            UILibrary.containerPortBodies(width: width, scroll: scroll)
                        }
                        state.containerPorts.prepare(
                            .init(
                                bodies: bodies,
                                viewport: Rect(
                                    0, UILibrary.contentTop - 8, width,
                                    height - UILibrary.contentTop + 8),
                                at: time))
                    }
                    prepare()
                    if pose.hasPrefix("split") {
                        if pose == "split-drag", let g = state.containerPorts.split.outer.layout {
                            time = 0.1
                            let x = g.hit.x + g.hit.width / 2, y = g.hit.y + g.hit.height / 2
                            _ = state.containerPorts.split.pointerDown(
                                UILibrarySplitPanesState.explorerDivider, x: x, y: y, at: time)
                            time = 0.2
                            _ = state.containerPorts.split.pointerMove(
                                x: g.horizontal ? g.bounds.x + g.bounds.width / 2 : x,
                                y: g.horizontal ? y : g.bounds.y + g.bounds.height / 2, at: time)
                            time = 0.26
                        } else if pose == "split-collapsed" {
                            time = 0.1
                            _ = state.containerPorts.split.key(
                                "Home", focused: UILibrarySplitPanesState.explorerDivider, at: time)
                            _ = state.containerPorts.split.setDividerValue(
                                50, for: UILibrarySplitPanesState.terminalDivider, at: time)
                            time = 1
                        } else if pose == "split-reset" {
                            time = 0.1
                            _ = state.containerPorts.split.setDividerValue(
                                50, for: UILibrarySplitPanesState.explorerDivider, at: time)
                            time = 0.2
                            _ = state.containerPorts.split.doubleClick(
                                UILibrarySplitPanesState.explorerDivider, at: time)
                            time = 1
                        }
                    } else if pose.hasPrefix("tree"), pose != "tree-default" {
                        time = 0.1
                        _ = state.containerPorts.tree.activate("layout.big-tree.all", at: time)
                        prepare()
                        if pose == "tree-end" {
                            time = 0.2
                            _ = state.containerPorts.tree.key(
                                "End", focused: "layout.big-tree.row.mono", at: time)
                        }
                        if pose == "tree-scroll" {
                            let body = UILibrary.withComponentHeights(state: state) {
                                UILibrary.containerPortBodies(width: width, scroll: scroll)[160]!
                            }
                            if let r = state.containerPorts.tree.contentBounds(in: body) {
                                time = 0.2
                                _ = state.containerPorts.tree.scrollResult(
                                    by: 118_000, atX: r.x + 20, y: r.y + 20, in: body, at: time)
                            }
                        }
                        time = 1
                    } else if pose.hasPrefix("accordion"), pose != "accordion-default" {
                        time = 0.1
                        _ = state.containerPorts.accordion.activate(
                            "data.accordion.parts.trigger.returns", at: time)
                        time = pose == "accordion-motion" ? 0.23 : 1
                        prepare()
                        if pose == "accordion-retained" {
                            time = 1.1
                            _ = state.containerPorts.accordion.activate(
                                "data.accordion.parts.panel.returns.email", at: time)
                            time = 1.2
                            _ = state.containerPorts.accordion.activate(
                                "data.accordion.parts.trigger.shipping", at: time)
                            time = 2
                            prepare()
                            time = 2.1
                            _ = state.containerPorts.accordion.activate(
                                "data.accordion.parts.trigger.returns", at: time)
                            time = 3
                        }
                    }
                    prepare()
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    try UILibrary.withComponentHeights(state: state) {
                        let
                            viewport = Rect(
                                0, UILibrary.contentTop - 8, width,
                                height - UILibrary.contentTop + 8),
                            card = UILibrary.card(index, width: width, scroll: scroll)
                        guard viewport.contains(card, tolerance: 0.01) else {
                            throw ContainerRenderFailure(message: "Target card clipped: " + pose)
                        }
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            presentation: presentation)
                        _ = try JSONEncoder().encode(list.commands)
                        guard UIDrawingLayer.inspect(list.commands) != nil else {
                            throw ContainerRenderFailure(message: "Invalid drawing tree")
                        }
                        let prefix =
                            index == 159
                            ? "layout.split."
                            : index == 160 ? "layout.big-tree." : "data.accordion.parts."
                        guard
                            list.hits.contains(where: {
                                ($0.keyboardID ?? $0.value).hasPrefix(prefix)
                            })
                        else { throw ContainerRenderFailure(message: "Missing specimen controls") }
                        let filename = "\(pose)-\(theme.rawValue)-\(Int(width)).png",
                            url = output.appendingPathComponent(filename)
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        guard
                            let destination = CGImageDestinationCreateWithURL(
                                url as CFURL, UTType.png.identifier as CFString, 1, nil)
                        else { throw ContainerRenderFailure(message: "PNG destination") }
                        CGImageDestinationAddImage(destination, image, nil)
                        guard CGImageDestinationFinalize(destination),
                            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                            let saved = CGImageSourceCreateImageAtIndex(source, 0, nil),
                            saved.width == Int(width), saved.height == Int(height)
                        else { throw ContainerRenderFailure(message: "PNG dimensions") }
                        let retained =
                            state.containerPorts.accordion.model.items.first {
                                $0.value == "returns"
                            }?.content.emailReturnLabel ?? false
                        if pose == "accordion-retained", !retained {
                            throw ContainerRenderFailure(
                                message: "Switch state lost across close/reopen")
                        }
                        if pose == "tree-end",
                            state.containerPorts.tree.model.selectedID != "pkgjson"
                        {
                            throw ContainerRenderFailure(
                                message: "End failed to reveal final source row")
                        }
                        evidence.append([
                            "file": filename, "pose": pose, "card": index, "width": width,
                            "height": height, "fullyVisible": true, "finiteCommands": true,
                            "treeNodes": state.containerPorts.tree.model.document.entries.count,
                            "treeMounted": state.containerPorts.tree.model.mountedPositions.count,
                            "treeSelected": state.containerPorts.tree.model.selectedID ?? "",
                            "retainedSwitch": retained,
                            "outerPaneSize": state.containerPorts.split.outer.size,
                            "nativeFocusAcknowledged": false,
                        ])
                    }
                }
            }
        }
        let files = try FileManager.default.contentsOfDirectory(
            at: output, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "png" }
        guard files.count == 54, evidence.count == 54,
            Set(files.map(\.lastPathComponent))
                == Set(evidence.compactMap { $0["file"] as? String })
        else { throw ContainerRenderFailure(message: "Unexpected PNG file set") }
        let metrics = try measureVirtualTreeCommands()
        let proof: [String: Any] = [
            "status": "passed", "count": 54, "desktopExecution": false,
            "sourceCommit": "83a885a0c3893547752ca8f33aea8c3add2ede92",
            "scope":
                "Actual catalog drawing and private Metal textures; model input is scripted without native focus, windows, OS input or cursor access.",
            "treeCommandBenchmark": metrics, "outputs": evidence,
        ]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("proof.json"), options: .atomic)
        print(
            "Exported54 catalog PNGs; virtual-tree command benchmark verified bounded scrolling work. No desktop APIs used."
        )
    }
    private static func measureVirtualTreeCommands() throws -> [String: Any] {
        var s = UILibraryVirtualTreeState()
        let h = s.measure(width: 444, viewportWidth: 1280), body = Rect(20, 0, 444, h),
            viewport = Rect(0, 0, 1280, 1100)
        s.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
        let start = ProcessInfo.processInfo.systemUptime
        _ = s.activate("layout.big-tree.all", at: 0)
        let expandMs = (ProcessInfo.processInfo.systemUptime - start) * 1000
        let flatten = s.model.flattenRevision, prefix = s.model.prefixRevision,
            tree = s.contentBounds(in: body)!
        var samples: [Double] = [], maxMounted = 0, maxCommands = 0
        for _ in 0..<120 {
            let before = ProcessInfo.processInfo.systemUptime
            _ = s.scrollResult(by: 187, atX: tree.x + 20, y: tree.y + 20, in: body, at: 0)
            s.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
            var list = DisplayList(width: 1280, height: 1100)
            s.draw(in: body, into: &list)
            samples.append((ProcessInfo.processInfo.systemUptime - before) * 1000)
            maxMounted = max(maxMounted, s.model.mountedPositions.count)
            maxCommands = max(maxCommands, list.commands.count)
        }
        guard flatten == s.model.flattenRevision, prefix == s.model.prefixRevision, maxMounted <= 32
        else {
            throw ContainerRenderFailure(
                message: "Tree scrolling rebuilt full indexes or exceeded mounted-row budget")
        }
        samples.sort()
        return [
            "nodes": s.model.document.entries.count, "frames": samples.count,
            "expandAllMs": expandMs, "commandGenerationMedianMs": samples[samples.count / 2],
            "commandGenerationP95Ms": samples[Int(Double(samples.count - 1) * 0.95)],
            "maximumMountedRows": maxMounted, "maximumTopLevelCommands": maxCommands,
            "fullFlattenRebuildsWhileScrolling": s.model.flattenRevision - flatten,
            "prefixRebuildsWhileScrolling": s.model.prefixRevision - prefix,
            "cpuCommandGenerationOnly": true, "hardwareFPSClaim": false,
        ]
    }
}
