import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Metal
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private struct ShowcaseRenderFailure: Error { let message: String }
    @MainActor static func renderShowcasePorts(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let poses = [
            "terminal-typing", "terminal-output", "terminal-complete", "terminal-replay",
            "comparison-thinking", "comparison-streaming", "comparison-complete",
            "comparison-voted", "audio-unacknowledged", "audio-playing", "voice-speed",
            "audio-full-shared",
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
            for width in [390.0, 768, 1280] {
                for pose in poses {
                    if width == 768, pose != "comparison-complete" { continue }
                    let index =
                        pose.hasPrefix("terminal")
                        ? 156
                        : pose.hasPrefix("comparison")
                            ? 157 : pose == "audio-full-shared" ? 17 : 158
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    state.mediaExampleVideo = false
                    let full = UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40,
                        column =
                            (UILibrary.contentWidth(width) - UILibrary.inset * 2 - Double(
                                UILibrary.columns(width: width) - 1) * UILibrary.cardGap)
                            / Double(UILibrary.columns(width: width)) - 40
                    var time = 0.0, height = 1800.0, scroll = 0.0, simulatedAudio = false
                    func prepare() {
                        var viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                        state.showcasePorts.measure(
                            .init(
                                fullWidth: full,
                                columnWidth: column,
                                viewport: viewport,
                                at: time))
                        height = max(
                            1100,
                            ceil(
                                (state.showcasePorts.heights[index] ?? 340) + UILibrary.contentTop
                                    + 40))
                        viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                        scroll = UILibrary.withComponentHeights(state: state) {
                            UILibrary.navigationScrollTarget(index, width: width, height: height)
                        }
                        let bodies = UILibrary.withComponentHeights(state: state) {
                            UILibrary.showcasePortBodies(width: width, scroll: scroll)
                        }
                        state.showcasePorts.prepare(
                            .init(
                                bodies: bodies,
                                viewport: viewport,
                                at: time,
                                reducedMotion: false))
                    }
                    prepare()
                    if pose.hasPrefix("terminal") {
                        time =
                            pose == "terminal-typing" ? 0.3 : pose == "terminal-output" ? 2.5 : 100
                        prepare()
                        if pose == "terminal-replay" {
                            _ = state.showcasePorts.activate("code.terminal.replay", at: 100.1)
                            time = 100.4
                        }
                    } else if pose.hasPrefix("comparison") {
                        time =
                            pose == "comparison-thinking"
                            ? 0.1 : pose == "comparison-streaming" ? 1 : 20
                        prepare()
                        if pose == "comparison-voted" {
                            guard state.showcasePorts.activate("ai.comparison.vote.1", at: 20.1)
                            else {
                                throw ShowcaseRenderFailure(message: "Comparison vote rejected")
                            }
                            time = 20.5
                        }
                    } else if pose != "audio-unacknowledged" {
                        let owner: UILibraryCompactAudioState.Owner =
                            pose == "voice-speed" ? .voice : .shared
                        time = 0.1
                        if owner == .voice {
                            _ = state.showcasePorts.audio.activate(
                                "media.compact.voice.speed", at: time)
                        } else {
                            _ = state.showcasePorts.audio.toggleShared(at: time)
                        }
                        let effects = state.showcasePorts.audio.takeEffects()
                        guard
                            let request = effects.compactMap({ effect -> UIAudioTrack.Request? in
                                if case .request(let target, let request) = effect, target == owner
                                {
                                    return request
                                }
                                return nil
                            }).last
                        else {
                            throw ShowcaseRenderFailure(message: "Missing fixture provider request")
                        }
                        let snapshot = UIAudioTrack.Snapshot(
                            ready: true, playing: owner == .shared, time: owner == .shared ? 8 : 0,
                            duration: 24, rate: owner == .voice ? 1.5 : 1)
                        let accepted = state.showcasePorts.audio.acknowledge(
                            owner: owner, request: request, snapshot: snapshot, at: 0.2)
                        guard accepted else {
                            throw ShowcaseRenderFailure(message: "Fixture acknowledgment rejected")
                        }
                        simulatedAudio = true
                        time = 1.5
                    }
                    prepare()
                    if pose == "terminal-complete", !state.showcasePorts.terminal.model.done {
                        throw ShowcaseRenderFailure(message: "Terminal did not finish")
                    }
                    if ["comparison-complete", "comparison-voted"].contains(pose),
                        !state.showcasePorts.comparison.model.streams.allSatisfy({
                            $0.phase == .done
                        })
                    {
                        throw ShowcaseRenderFailure(message: "Comparison did not finish")
                    }
                    if pose == "comparison-voted", state.showcasePorts.comparison.model.winner != 1
                    {
                        throw ShowcaseRenderFailure(
                            message: "Comparison vote winner was not retained")
                    }
                    var p = UILibraryPresentation()
                    p.time = time
                    p.hintTime = time
                    try UILibrary.withComponentHeights(state: state) {
                        let
                            viewport = Rect(
                                0, UILibrary.contentTop - 8, width,
                                height - UILibrary.contentTop + 8),
                            card = UILibrary.card(index, width: width, scroll: scroll)
                        guard viewport.contains(card, tolerance: 0.01) else {
                            throw ShowcaseRenderFailure(message: "Target card clipped")
                        }
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            presentation: p)
                        _ = try JSONEncoder().encode(list.commands)
                        guard UIDrawingLayer.inspect(list.commands) != nil else {
                            throw ShowcaseRenderFailure(message: "Invalid drawing tree")
                        }
                        let prefix =
                            pose.hasPrefix("terminal")
                            ? "code.terminal."
                            : pose.hasPrefix("comparison") ? "ai.comparison." : "media.compact."
                        guard
                            list.hits.contains(where: {
                                ($0.keyboardID ?? $0.value).hasPrefix(prefix)
                            })
                        else { throw ShowcaseRenderFailure(message: "Missing specimen controls") }
                        let filename = "\(pose)-\(theme.rawValue)-\(Int(width)).png",
                            url = output.appendingPathComponent(filename)
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        guard
                            let destination = CGImageDestinationCreateWithURL(
                                url as CFURL, UTType.png.identifier as CFString, 1, nil)
                        else { throw ShowcaseRenderFailure(message: "PNG destination") }
                        CGImageDestinationAddImage(destination, image, nil)
                        guard CGImageDestinationFinalize(destination),
                            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                            let saved = CGImageSourceCreateImageAtIndex(source, 0, nil),
                            saved.width == Int(width), saved.height == Int(height)
                        else { throw ShowcaseRenderFailure(message: "PNG encoding or dimensions") }
                        let toasts = state.showcasePorts.comparison.takeEffects().compactMap {
                            effect -> String? in
                            if case .toast(let value) = effect {
                                return value.title + ": " + value.description
                            }
                            return nil
                        }
                        if pose == "comparison-voted",
                            !toasts.contains(
                                "Vote recorded: "
                                    + state.showcasePorts.comparison.model.models[1].name
                                    + " wins this round")
                        {
                            throw ShowcaseRenderFailure(
                                message: "Missing recorded-vote success toast")
                        }
                        evidence.append([
                            "file": filename, "pose": pose, "card": index, "width": width,
                            "height": height,
                            "terminalDone": state.showcasePorts.terminal.model.done,
                            "comparisonWinner": state.showcasePorts.comparison.model.winner ?? -1,
                            "comparisonToasts": toasts,
                            "audioFixtureAcknowledgment": simulatedAudio,
                            "nativeAudioProviderUsed": false, "audioPlayed": false,
                            "nativeFocusAcknowledged": false, "fullyVisible": true,
                            "finiteCommands": true,
                        ])
                    }
                }
            }
        }
        let files = try FileManager.default.contentsOfDirectory(
            at: output, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "png" }
        guard files.count == 75, evidence.count == 75,
            Set(files.map(\.lastPathComponent))
                == Set(evidence.compactMap { $0["file"] as? String })
        else { throw ShowcaseRenderFailure(message: "Unexpected PNG file set") }
        let proof: [String: Any] = [
            "status": "passed", "count": 75, "desktopExecution": false,
            "sourceCommit": "83a885a0c3893547752ca8f33aea8c3add2ede92",
            "scope":
                "Actual UILibrary.draw and private Metal textures. Audio state poses use explicitly simulated typed provider snapshots for layout only; no AVAudioPlayer, sound, native focus, clipboard or OS input. Comparison success toast is checked as a model effect; its native overlay remains host-owned.",
            "outputs": evidence,
        ]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("proof.json"), options: .atomic)
        print(
            "Exported75 actual catalog PNGs; audio provider snapshots are layout fixtures, no audio was played."
        )
    }
}
