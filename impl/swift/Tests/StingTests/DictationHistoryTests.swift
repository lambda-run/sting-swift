import AVFoundation
import Foundation
import Testing
import StingSpeech

struct DictationHistoryTests {
    @Test func savedAudioDecodesAfterCaptureRemovalEvenWithoutAACEncoder() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = try AudioRecordingFile(sampleRate: 16_000)
        let samples = (0..<32_000).map { Float(sin(Double($0) * 2 * .pi * 440 / 16_000)) * 0.3 }
        try await writer.append(samples)
        let source = await writer.finish()
        defer { try? FileManager.default.removeItem(at: source) }
        let originalData = try Data(contentsOf: source)
        let history = DictationHistory(directory: directory)
        let entry = try await history.save(text: "Two seconds", duration: 2, audioURL: source)
        let audio = try #require(await history.audioURL(for: entry))
        try FileManager.default.removeItem(at: source)
        #expect(["m4a", "caf"].contains(audio.pathExtension))
        let file = try AVAudioFile(forReading: audio)
        if audio.pathExtension == "m4a" {
            #expect(file.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC)
            #expect(try Data(contentsOf: audio).count < originalData.count / 2)
        } else {
            #expect(try Data(contentsOf: audio) == originalData)
        }
        let decoded = try PCMRecording.read(audio)
        #expect(abs(decoded.duration - 2) < 0.15)
        #expect(decoded.samples.contains { abs($0) > 0.15 })
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 2)
        #expect(
            (try FileManager.default.attributesOfItem(atPath: audio.path)[.posixPermissions]
                as? NSNumber)?.intValue == 0o600)
        try await history.discardAudio(entry)
        try await history.discardAudio(entry)
        #expect(try await history.audioURL(for: entry) == nil)
        try await history.discard(entry)
        try await history.discard(entry)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func legacyCAFMetadataRemainsReadableAndDiscardable() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        let entry = try await history.save(text: "Legacy recording", duration: 0.1)
        let writer = try AudioRecordingFile(sampleRate: 16_000)
        try await writer.append([Float](repeating: 0.1, count: 1_600))
        let source = await writer.finish()
        defer { try? FileManager.default.removeItem(at: source) }
        let legacy = entry.deletingPathExtension().appendingPathExtension("caf")
        try FileManager.default.copyItem(at: source, to: legacy)
        var json = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: entry)) as? [String: Any])
        json["audioFile"] = legacy.lastPathComponent
        try JSONSerialization.data(withJSONObject: json).write(to: entry, options: .atomic)
        #expect(try await history.audioURL(for: entry) == legacy)
        #expect(try PCMRecording.read(legacy).samples.count == 1_600)
        try await history.discard(entry)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
    }

    @Test func invalidAudioAndCancelledSaveLeaveNoHistoryArtifacts() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        let missing = directory.appendingPathComponent("absent.caf")
        do {
            _ = try await history.save(text: "Invalid recording", duration: 1, audioURL: missing)
            Issue.record("Invalid audio was committed")
        } catch {}
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await history.save(text: "Cancelled", duration: 1)
        }
        do {
            _ = try await cancelled.value
            Issue.record("Cancelled history was committed")
        } catch { #expect(error is CancellationError) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func directoryAliasesWorkButMetadataAndAudioCannotEscapeHistory() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let real = base.appendingPathComponent("history"),
            alias = base.appendingPathComponent("alias")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        let history = DictationHistory(directory: alias)
        let saved = try await history.save(text: "Alias", duration: 1)
        let realEntry = real.appendingPathComponent(saved.lastPathComponent)
        #expect(try await history.audioURL(for: realEntry) == nil)

        let outside = base.appendingPathComponent("outside.json")
        try FileManager.default.copyItem(at: realEntry, to: outside)
        let linked = real.appendingPathComponent("linked.json")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: outside)
        do {
            _ = try await history.audioURL(for: linked)
            Issue.record("History read an external metadata symlink")
        } catch { #expect(error is SpeechError) }

        var json = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: realEntry)) as? [String: Any])
        json["audioFile"] = "../outside.caf"
        try JSONSerialization.data(withJSONObject: json).write(to: realEntry, options: .atomic)
        do {
            _ = try await history.audioURL(for: realEntry)
            Issue.record("History accepted an escaping audio path")
        } catch { #expect(error is SpeechError) }
    }
}
