import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import StingRender

package enum MediaPreviewLoader {
    /// Runs on a utility task. Audio reads bounded windows across the recording.
    package static func load(source: String, kind: MediaPreviewKind) async -> MediaPreview? {
        guard source.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: source)
        do {
            switch kind {
            case .video:
                let asset = AVURLAsset(url: url)
                let duration = try await asset.load(.duration)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 960, height: 640)
                let (image, _) = try await generator.image(at: .zero)
                guard !Task.isCancelled else { return nil }
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
                    "StingMediaPreviews", isDirectory: true)
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true)
                let output = directory.appendingPathComponent(UUID().uuidString + ".jpg")
                guard
                    let destination = CGImageDestinationCreateWithURL(
                        output as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
                else { return nil }
                CGImageDestinationAddImage(
                    destination, image,
                    [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
                guard CGImageDestinationFinalize(destination) else {
                    try? FileManager.default.removeItem(at: output)
                    return nil
                }
                return MediaPreview(
                    posterPath: output.path, duration: CMTimeGetSeconds(duration),
                    aspectRatio: Double(image.width) / Double(image.height))
            case .audio:
                return audio(source: source)
            }
        } catch { return nil }
    }
    package static func audio(source: String) -> MediaPreview? {
        let url = URL(fileURLWithPath: source)
        do {
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            guard format.sampleRate > 0, file.length > 0,
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048)
            else { return nil }
            var peaks: [Double] = []
            for index in 0..<96 {
                guard !Task.isCancelled else { return nil }
                file.framePosition = min(
                    file.length - 1, AVAudioFramePosition(Double(file.length) * Double(index) / 96))
                try file.read(
                    into: buffer,
                    frameCount: AVAudioFrameCount(min(2048, file.length - file.framePosition)))
                guard let channels = buffer.floatChannelData else { return nil }
                var peak = 0.0
                for channel in 0..<Int(format.channelCount) {
                    for sample in 0..<Int(buffer.frameLength) {
                        peak = max(peak, abs(Double(channels[channel][sample])))
                    }
                }
                peaks.append(peak)
            }
            let maximum = peaks.max() ?? 0
            return MediaPreview(
                waveform: peaks.map { maximum > 0 ? sqrt($0 / maximum) : 0 },
                duration: Double(file.length) / format.sampleRate)
        } catch { return nil }
    }

}

package typealias AudioPlaybackPosition = MediaPlaybackPosition

package struct MediaPreviewRegion {
    package let rect, viewport: Rect
    package let source: String
    package let kind: MediaPreviewKind
    package let id: String
    package let resourceID: String?
}

/// Expands logical media markers before native accessibility receives the frame.
package enum MediaPreviewPainter {
    package static func regions(in frame: DisplayList, visibleOnly: Bool = true)
        -> [MediaPreviewRegion]
    {
        var clips = DisplayClipStack(viewport: Rect(0, 0, frame.width, frame.height))
        var regions: [MediaPreviewRegion] = []
        for command in frame.commands {
            clips.consume(command)
            switch command {
            case .mediaPreview(let rect, let source, let kind):
                let matches =
                    frame.inlineMedia?.filter { $0.source == source && ($0.kind ?? .video) == kind }
                    ?? []
                let region =
                    matches.first(where: { $0.rect == rect })
                    ?? (matches.count == 1 ? matches[0] : nil)
                let viewport = rect.clipped(to: clips.current).clipped(
                    to: region?.viewport ?? clips.current)
                if !visibleOnly || (viewport.width > 0 && viewport.height > 0) {
                    regions.append(
                        .init(
                            rect: rect, viewport: viewport, source: source, kind: kind,
                            id: region?.id ?? source, resourceID: region?.resourceID))
                }
            default: break
            }
        }
        return regions
    }
    package static func apply(
        to frame: inout DisplayList, previews: [String: MediaPreview],
        audio: AudioPlaybackPosition? = nil,
        failures: [String: String] = [:], at time: Double = 0, reduceMotion: Bool = false,
        focused: String? = nil,
        focusViewport: Rect? = nil, typedPreviews: [String: MediaPreview] = [:],
        iconProgress: [String: Double] = [:]
    ) {
        let regions = regions(in: frame)
        let allRegions = self.regions(in: frame, visibleOnly: false)
        let ids = Set(allRegions.map(\.id)), sources = Set(allRegions.map(\.source)),
            resources = Set(allRegions.compactMap(\.resourceID))
        frame.hits.removeAll { hit in
            (hit.action == .playVideo && ids.contains(hit.value))
                || (hit.action == .playAudio && sources.contains(hit.value))
                || (hit.action == .audioPlayback && resources.contains(hit.value))
        }
        var commands: [DrawCommand] = []
        for command in frame.commands {
            switch command {
            case .mediaPreview(let rect, let source, let kind):
                guard
                    let region = regions.first(where: {
                        $0.rect == rect && $0.source == source && $0.kind == kind
                    })
                else { continue }
                var media = DisplayList(width: frame.width, height: frame.height)
                UIMediaPreview.draw(
                    kind: kind, source: source,
                    preview: source.hasPrefix("/")
                        ? (typedPreviews[MediaControlTarget(source, kind).encoded]
                            ?? previews[source]) : (previews[source] ?? MediaPreview()),
                    position: audio, resourceID: region.resourceID, videoID: region.id,
                    failure: failures[MediaControlTarget(source, kind).encoded] ?? failures[source],
                    in: rect, at: time, reduceMotion: reduceMotion,
                    focused: focusViewport?.contains(rect) == false ? nil : focused,
                    iconProgress: iconProgress[source] ?? 1, into: &media)
                commands.append(.clip(region.viewport))
                commands += media.commands
                commands.append(.unclip)
                for var hit in media.hits {
                    if hit.action == .feedbackStatus || hit.action == .seekAudio {
                        hit.rect = hit.rect.clipped(to: region.viewport)
                    } else if !region.viewport.contains(hit.rect) {
                        continue
                    }
                    if hit.action == .seekAudio, (hit.rect.width < 24 || hit.rect.height < 12) {
                        continue
                    }
                    if hit.rect.width > 0, hit.rect.height > 0 { frame.hits.append(hit) }
                }
            default: commands.append(command)
            }
        }
        frame.commands = commands
    }
}
