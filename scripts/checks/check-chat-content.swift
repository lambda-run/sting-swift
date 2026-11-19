import StingAppKit
import AppKit
import AVKit
import CoreText
import StingRender

@main enum ChatContentCheck {
    @MainActor static func main() async throws {
        guard CommandLine.arguments.contains("--allow-desktop") else {
            FileHandle.standardError.write(
                Data(
                    "Desktop checks require an explicit user request and --allow-desktop. Use scripts/checks/check-ui-library.sh for headless validation.\n"
                        .utf8))
            exit(2)
        }
        _ = NSApplication.shared
        let pasteboard = NSPasteboard.general
        let saved = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        defer {
            pasteboard.clearContents()
            let items = saved.map { values in
                let item = NSPasteboardItem()
                for (type, data) in values { item.setData(data, forType: type) }
                return item
            }
            pasteboard.writeObjects(items)
        }
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 600))
        let actions = ChatContentActions()
        var code = DisplayList(width: 500, height: 600)
        MarkdownRenderer().draw(
            markdown: "```swift\n    let value = 1\n```", in: Rect(0, 0, 500, 600), into: &code)
        let copy = code.hits.first { $0.action == .copyText }!
        precondition(actions.perform(copy, in: parent, frame: code))
        precondition(pasteboard.string(forType: .string) == "    let value = 1\n")
        actions.update(&code, in: parent)
        precondition(
            code.commands.contains {
                if case .centerText(_, "Copied", _, _, _) = $0 { true } else { false }
            })

        var rich = DisplayList(width: 500, height: 600)
        MarkdownRenderer().draw(
            markdown: "**Bold** then *italic* and `code`", in: Rect(0, 0, 500, 600), into: &rich)
        let row = rich.textDocuments[0].lines[0]
        let textLine = CTLineCreateWithAttributedString(
            TextTypography.attributed(row.runs!, size: row.size))
        let position = (row.text as NSString).range(of: "italic").location + 2
        let x = CTLineGetOffsetForStringIndex(textLine, position, nil)
        let selection = RenderedTextSelection()
        precondition(
            selection.begin(
                at: CGPoint(x: row.rect.x + x, y: row.rect.y + 8), in: rich, clicks: 2,
                extend: false))
        precondition(selection.selection?.selectedText == "italic")
        var table = DisplayList(width: 500, height: 600)
        MarkdownRenderer().draw(
            markdown: "| First | Second |\n| --- | --- |\n| A | B |", in: Rect(0, 0, 500, 600),
            into: &table)
        let second = table.textDocuments[0].lines.first { $0.text == "Second" }!
        precondition(
            selection.begin(
                at: CGPoint(x: second.rect.x + 8, y: second.rect.y + 8), in: table, clicks: 2,
                extend: false))
        precondition(selection.selection?.selectedText == "Second")

        let path = FileManager.default.currentDirectoryPath + "/dist/chat-qa/assets/motion-demo.mp4"
        let media = MediaContent(source: path)!
        var video = DisplayList(width: 500, height: 600)
        media.draw(
            in: Rect(0, 0, 500, 300), viewport: Rect(0, 0, 500, 600), id: "video", into: &video)
        precondition(
            actions.perform(video.hits.first { $0.action == .playVideo }!, in: parent, frame: video)
        )
        let host = parent.subviews.first!, playerView = host.subviews.first as! AVPlayerView,
            player = playerView.player!
        let playable = try await player.currentItem!.asset.load(.isPlayable)
        precondition(playable && playerView.controlsStyle == .inline)
        video.inlineMedia = [
            InlineMediaRegion(
                id: "video", source: path, rect: Rect(10, -40, 400, 240),
                viewport: Rect(0, 0, 500, 100))
        ]
        actions.update(&video, in: parent)
        precondition(host.frame == NSRect(x: 10, y: 0, width: 400, height: 100))
        precondition(playerView.frame.minY == -40)
        video.inlineMedia = []
        actions.update(&video, in: parent)
        precondition(parent.subviews.isEmpty && player.rate == 0)
        let poster = await MediaPreviewLoader.load(source: path, kind: .video)
        precondition(poster?.posterPath != nil && poster!.duration > 1.8)
        let bitmap = NSBitmapImageRep(
            data: try Data(contentsOf: URL(fileURLWithPath: poster!.posterPath!)))!
        precondition(bitmap.pixelsWide > 0 && bitmap.pixelsWide <= 960)
        precondition(
            bitmap.colorAt(x: 10, y: bitmap.pixelsHigh / 2)
                != bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2),
            "Poster must contain the decoded frame, not a solid placeholder")
        let audioPath =
            FileManager.default.currentDirectoryPath + "/dist/chat-qa/assets/voice-demo.wav"
        let waveform = await MediaPreviewLoader.load(source: audioPath, kind: .audio)
        precondition(waveform?.waveform.count == 96 && waveform!.duration > 7.9)
        precondition(waveform!.waveform.max()! - waveform!.waveform.min()! > 0.5)
        let playback = InlineAudioPlayback { _ in }
        try playback.toggle(resourceID: audioPath, url: URL(fileURLWithPath: audioPath))
        precondition(playback.isPlaying)
        try playback.seek(
            resourceID: audioPath, url: URL(fileURLWithPath: audioPath), fraction: 0.5)
        precondition(abs(playback.currentTime - 4) < 0.2)
        try playback.toggle(resourceID: audioPath, url: URL(fileURLWithPath: audioPath))
        precondition(!playback.isPlaying && playback.currentTime >= 4)
        try playback.toggle(resourceID: audioPath, url: URL(fileURLWithPath: audioPath))
        precondition(playback.isPlaying && playback.currentTime >= 4)
        try playback.toggle(resourceID: audioPath, url: URL(fileURLWithPath: audioPath))
        var waveFrame = DisplayList(width: 500, height: 200)
        waveFrame.commands = [
            .clip(Rect(20, 20, 300, 60)), .mediaPreview(Rect(20, 20, 300, 46), audioPath, .audio),
            .unclip,
        ]
        MediaPreviewPainter.apply(
            to: &waveFrame, previews: [audioPath: waveform!],
            audio: AudioPlaybackPosition(source: audioPath, time: 4, duration: 8, playing: false))
        precondition(
            waveFrame.hits.filter { $0.action == .seekAudio }.count == 1
                && waveFrame.hits.contains { $0.action == .playAudio })
        precondition(
            waveFrame.commands.contains {
                if case .text(_, "0:04 / 0:08", _, _, _) = $0 { true } else { false }
            })
        print(
            "Native chat checks passed: code copy, styled/table selection, inline video clipping, decoded first-frame poster, real 96-bin waveform, 50% seek, pause/resume position, and elapsed-time display"
        )
    }
}
