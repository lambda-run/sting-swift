import AVFoundation
import Darwin
import Dispatch
import Foundation

private enum HistoryFormat {
    static let version = 1
    static let transcriptExtension = "json"
    static let audioExtension = "m4a"
    static let queueLabel = "sting.dictation.history"
    static let chunkFrames: AVAudioFrameCount = 16_384
    static let directoryPermissions = 0o700
    static let filePermissions = 0o600
    static let maximumMeetingEntryBytes = 16_777_216
}

package struct MeetingListing: Sendable {
    package let records: [MeetingRecord]
    package let unreadableEntryCount: Int
}

/// GCD encoding cannot inherit task cancellation. This flag bridges only that
/// OS boundary; history state and all public operations belong to the actor.
private final class HistoryCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.withLock { cancelled = true } }
    func check() throws {
        if lock.withLock({ cancelled }) { throw CancellationError() }
    }
}

/// Portable transcript metadata and audio, private to this Mac. Prefer AAC,
/// retaining the original recording when compression is unavailable.
public actor DictationHistory {
    public struct Entry: Codable, Sendable {
        public let version: Int
        public let id: UUID
        public let createdAt: Date
        public let duration: Double
        public let text: String
        public var audioFile: String?
        public var diarization: SpeakerDiarization?
        public var meeting: MeetingMetadata?
        public init(version: Int = 1, id: UUID, createdAt: Date, duration: Double, text: String,
                    audioFile: String? = nil, diarization: SpeakerDiarization? = nil, meeting: MeetingMetadata? = nil) {
            self.version = version; self.id = id; self.createdAt = createdAt
            self.duration = duration; self.text = text; self.audioFile = audioFile
            self.diarization = diarization; self.meeting = meeting
        }
    }
    private let directory: URL
    private let io = DispatchQueue(label: HistoryFormat.queueLabel, qos: .utility)
    public init(directory: URL) { self.directory = directory.standardizedFileURL }

    /// Update only the derived speaker metadata, preserving any newer audio changes.
    /// A deleted entry is never recreated by a late background result.
    public func setDiarization(_ result: SpeakerDiarization, for entryURL: URL,
                               matchingDuration: Double? = nil, preserveNames: Bool = false) async throws {
        let directory = self.directory
        try await perform {
            var entry = try Self.read(entryURL, in: directory)
            if let matchingDuration, entry.duration != matchingDuration { throw CancellationError() }
            var result = result
            if preserveNames {
                result.identities = result.identities?.map { identity in
                    var identity = identity
                    if let saved = entry.diarization?.identities?.first(where: { $0.speaker == identity.speaker }) {
                        identity.confirmedName = saved.confirmedName
                    }
                    return identity
                }
            }
            try entry.validate(result)
            entry.diarization = result
            try Self.write(entry, to: entryURL)
        }
    }

    public func readEntry(_ url: URL) async throws -> Entry {
        let directory = self.directory
        return try await perform { try Self.read(url, in: directory) }
    }

    package func restoreInterruptedMeeting(_ entry: Entry) async throws -> (URL, Entry) {
        let directory = self.directory
        let url = directory.appendingPathComponent(entry.id.uuidString)
            .appendingPathExtension(HistoryFormat.transcriptExtension)
        return try await perform {
            try Self.validate(url, in: directory)
            let manager = FileManager.default
            if manager.fileExists(atPath: url.path) {
                let saved = try Self.read(url, in: directory)
                guard saved.id == entry.id else { throw SpeechError.invalidAudio }
                return (url, saved)
            }
            if let report = entry.diarization { try entry.validate(report) }
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: HistoryFormat.directoryPermissions])
            try Self.write(entry, to: url)
            return (url, entry)
        }
    }

    /// Merge naming independently of diarization so retries never replace edits.
    @discardableResult
    public func setSpeakerSuggestions(_ suggestions: [SpeakerIdentity], title: String? = nil,
                                      for url: URL, matching segments: [SpeakerSegment]? = nil) async throws
        -> SpeakerDiarization
    {
        let directory = self.directory
        return try await perform {
            var entry = try Self.read(url, in: directory)
            guard var result = entry.diarization, result.status == .complete,
                  segments == nil || segments == result.segments else {
                throw SpeechError.invalidAudio
            }
            let existing = result.identities ?? []
            result.identities = Set(result.segments.map(\.speaker)).sorted().map { speaker in
                var identity = suggestions.first { $0.speaker == speaker }
                    ?? existing.first { $0.speaker == speaker } ?? SpeakerIdentity(speaker: speaker)
                identity.confirmedName = existing.first { $0.speaker == speaker }?.confirmedName
                return identity
            }
            try entry.validate(result)
            entry.diarization = result
            if let title {
                guard !title.isEmpty, title.count <= 120, !title.contains(where: \.isNewline) else {
                    throw SpeechError.invalidAudio
                }
                if entry.meeting == nil { entry.meeting = MeetingMetadata(transcript: entry.text) }
                entry.meeting?.suggestedTitle = title
            }
            try Self.write(entry, to: url)
            return result
        }
    }

    @discardableResult
    public func renameSpeaker(_ speaker: Int, name: String, for url: URL) async throws
        -> SpeakerDiarization
    {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count <= 80, !name.contains("\n") else { throw SpeechError.invalidAudio }
        let directory = self.directory
        return try await perform {
            var entry = try Self.read(url, in: directory)
            guard var result = entry.diarization,
                  result.status == .complete || (entry.meeting?.continuationCount ?? 0) > 0,
                  result.segments.contains(where: { $0.speaker == speaker }) else {
                throw SpeechError.invalidAudio
            }
            var identities = result.identities ?? []
            let index: Int
            if let found = identities.firstIndex(where: { $0.speaker == speaker }) { index = found }
            else { identities.append(SpeakerIdentity(speaker: speaker)); index = identities.count - 1 }
            identities[index].confirmedName = name.isEmpty ? nil : name
            result.identities = identities
            try entry.validate(result)
            entry.diarization = result
            try Self.write(entry, to: url)
            return result
        }
    }

    public func renameMeeting(_ title: String, for url: URL) async throws -> MeetingMetadata {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count <= 120, !title.contains(where: \.isNewline) else { throw SpeechError.invalidAudio }
        let directory = self.directory
        return try await perform {
            var entry = try Self.read(url, in: directory)
            var metadata = entry.meeting ?? MeetingMetadata(transcript: entry.text)
            metadata.confirmedTitle = title.isEmpty ? nil : title
            entry.meeting = metadata
            try Self.write(entry, to: url)
            return metadata
        }
    }

    public func meetings() async throws -> [MeetingRecord] {
        try await meetingListing().records
    }

    package func meetingListing() async throws -> MeetingListing {
        let directory = self.directory
        return try await perform {
            let urls: [URL]
            do {
                urls = try FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])
            } catch let error as CocoaError
                where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
            {
                return MeetingListing(records: [], unreadableEntryCount: 0)
            }
            var records: [MeetingRecord] = []
            var unreadableEntryCount = 0
            for url in urls where url.pathExtension == HistoryFormat.transcriptExtension {
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                    size <= HistoryFormat.maximumMeetingEntryBytes,
                    let entry = try? Self.read(url, in: directory)
                else {
                    unreadableEntryCount += 1
                    continue
                }
                guard entry.meeting != nil else { continue }
                records.append(MeetingRecord(url: url, entry: entry))
            }
            records.sort { $0.entry.createdAt > $1.entry.createdAt }
            return MeetingListing(records: records, unreadableEntryCount: unreadableEntryCount)
        }
    }

    /// Read the recorded filename from metadata. Older CAF entries still work.
    public func audioURL(for entryURL: URL) async throws -> URL? {
        let directory = self.directory
        return try await perform {
            let entry = try Self.read(entryURL, in: directory)
            return try Self.audioURL(entry, in: directory)
        }
    }

    public func discard(_ entryURL: URL) async throws {
        let directory = self.directory
        try await perform { try Self.discard(entryURL, in: directory) }
    }

    public func discardAudio(_ entryURL: URL) async throws {
        let directory = self.directory
        try await perform {
            var entry = try Self.read(entryURL, in: directory)
            guard let audio = try Self.audioURL(entry, in: directory) else { return }
            try Self.removeIfPresent(audio)
            entry.audioFile = nil
            try Self.write(entry, to: entryURL)
        }
    }

    @discardableResult public func save(text: String, duration: Double, audioURL: URL? = nil,
                                      isMeeting: Bool = false, id: UUID = UUID(),
                                      createdAt: Date = Date(), recordingIssue: String? = nil)
        async throws -> URL
    {
        try Task.checkCancellation()
        let directory = self.directory, cancellation = HistoryCancellation()
        let transcript = directory.appendingPathComponent(id.uuidString).appendingPathExtension(
            HistoryFormat.transcriptExtension)
        var metadata = MeetingMetadata(transcript: text)
        metadata.recordingIssue = recordingIssue
        let meeting = isMeeting ? metadata : nil
        do {
            let saved = try await withTaskCancellationHandler {
                try await perform {
                    try Self.save(
                        text: text, duration: duration, audioURL: audioURL, id: id,
                        directory: directory, transcript: transcript, cancellation: cancellation,
                        meeting: meeting, createdAt: createdAt)
                }
            } onCancel: {
                cancellation.cancel()
            }
            try Task.checkCancellation()
            return saved
        } catch {
            // Includes cancellation after the disk operation committed but before
            // the caller received it. Never leave an undelivered history pair.
            try? await perform { try Self.discard(transcript, in: directory) }
            throw error
        }
    }

    /// Commit the finished recording before switching the transcript to it.
    /// A failed append leaves the existing text and audio available.
    package func appendMeeting(at url: URL, text: String, duration: Double, audio: URL?,
                               report: SpeakerDiarization?, issue: String?) async throws
        -> (previous: Entry, saved: Entry, offset: Double)
    {
        try Task.checkCancellation()
        let directory = self.directory, cancellation = HistoryCancellation()
        return try await withTaskCancellationHandler {
            try await perform {
                let previous = try Self.read(url, in: directory)
                guard previous.meeting != nil, previous.meeting?.isRecording != true,
                      duration.isFinite, duration > 0 else { throw SpeechError.invalidAudio }
                let oldAudio = try Self.audioURL(previous, in: directory)
                let token = UUID().uuidString
                let joined = audio.map { _ in directory.appendingPathComponent(token + ".caf") }
                let staged = directory.appendingPathComponent("." + token + ".json")
                defer { try? Self.removeIfPresent(staged) }
                do {
                    let audioOffset: Double
                    if let audio, let joined {
                        audioOffset = try Self.joinAudio(oldAudio, audio, to: joined, cancellation: cancellation)
                    } else {
                        audioOffset = previous.duration
                    }
                    // A transcript whose audio was removed still occupies its original timeline.
                    let offset = oldAudio == nil ? previous.duration
                        : (previous.meeting?.audioStart ?? 0) + audioOffset
                    var saved = previous.continuing(text: text, duration: duration, offset: offset, report: report)
                    saved.meeting?.recordingIssue = issue
                    if let joined {
                        saved.audioFile = joined.lastPathComponent
                        if oldAudio == nil { saved.meeting?.audioStart = previous.duration }
                    }
                    if let result = saved.diarization { try saved.validate(result) }
                    try Self.write(saved, to: staged)
                    try cancellation.check()
                    guard rename(staged.path, url.path) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    if joined != nil, let oldAudio { try? Self.removeIfPresent(oldAudio) }
                    return (previous, saved, offset)
                } catch {
                    if let joined { try? Self.removeIfPresent(joined) }
                    throw error
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    private static func joinAudio(_ previous: URL?, _ next: URL, to target: URL,
                                  cancellation: HistoryCancellation) throws -> Double {
        let rate = 16_000.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: HistoryFormat.chunkFrames)
        else { throw SpeechError.invalidAudio }
        var output: AVAudioFile? = try AVAudioFile(forWriting: target, settings: format.settings)
        try FileManager.default.setAttributes([.posixPermissions: HistoryFormat.filePermissions],
                                              ofItemAtPath: target.path)
        func write(_ samples: [Float]) throws {
            var offset = 0
            while offset < samples.count {
                try cancellation.check()
                let count = min(Int(outputBuffer.frameCapacity), samples.count - offset)
                outputBuffer.frameLength = AVAudioFrameCount(count)
                samples.withUnsafeBufferPointer { values in
                    outputBuffer.floatChannelData![0].update(from: values.baseAddress! + offset, count: count)
                }
                try output?.write(from: outputBuffer)
                offset += count
            }
        }
        func copy(_ source: URL) throws {
            let input = try AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false)
            guard input.length > 0, let buffer = AVAudioPCMBuffer(
                pcmFormat: input.processingFormat, frameCapacity: HistoryFormat.chunkFrames)
            else { throw SpeechError.invalidAudio }
            let resampler = PCMStreamResampler(outputRate: rate)
            while input.framePosition < input.length {
                try cancellation.check()
                try input.read(into: buffer, frameCount: HistoryFormat.chunkFrames)
                guard buffer.frameLength > 0, let samples = PCMRecording.copyMonoSamples(from: buffer)
                else { throw SpeechError.invalidAudio }
                try write(resampler.append(PCMRecording(samples: samples, sampleRate: input.processingFormat.sampleRate)))
            }
            try write(resampler.finish())
        }
        if let previous { try copy(previous) }
        let offset = Double(output?.length ?? 0) / rate
        try copy(next)
        output = nil
        return offset
    }

    private func perform<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws
        -> T
    {
        try await withCheckedThrowingContinuation { continuation in
            io.async { continuation.resume(with: Result(catching: operation)) }
        }
    }

    private static func save(
        text: String, duration: Double, audioURL: URL?, id: UUID, directory: URL,
        transcript: URL, cancellation: HistoryCancellation, meeting: MeetingMetadata?, createdAt: Date
    ) throws -> URL {
        try cancellation.check()
        let fm = FileManager.default
        try fm.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: HistoryFormat.directoryPermissions])
        var audioName = audioURL.map { _ in id.uuidString + "." + HistoryFormat.audioExtension }
        var audio = audioName.map { directory.appendingPathComponent($0) }
        var staged = directory.appendingPathComponent("." + id.uuidString).appendingPathExtension(
            HistoryFormat.audioExtension)
        do {
            if let audioURL {
                do {
                    try transcode(audioURL, to: staged, cancellation: cancellation)
                } catch {
                    try cancellation.check()
                    // Compression is optional. Keep valid source audio when a
                    // native encoder is unavailable, rather than losing history.
                    let source = try AVAudioFile(forReading: audioURL)
                    guard source.length > 0 else { throw SpeechError.invalidAudio }
                    try removeIfPresent(staged)
                    let sourceExtension = audioURL.pathExtension.isEmpty
                        ? "audio" : audioURL.pathExtension.lowercased()
                    let preservedName = id.uuidString + ".original." + sourceExtension
                    audioName = preservedName
                    audio = directory.appendingPathComponent(preservedName)
                    staged = directory.appendingPathComponent("." + id.uuidString)
                        .appendingPathExtension(sourceExtension)
                    try fm.copyItem(at: audioURL, to: staged)
                }
                try fm.setAttributes(
                    [.posixPermissions: HistoryFormat.filePermissions], ofItemAtPath: staged.path)
                try cancellation.check()
                guard let audio else { throw SpeechError.invalidAudio }
                try fm.moveItem(at: staged, to: audio)
            }
            try cancellation.check()
            let entry = Entry(
                version: HistoryFormat.version, id: id, createdAt: createdAt, duration: duration,
                text: text, audioFile: audioName, meeting: meeting)
            // Publish the JSON last: a visible entry always points to finalized audio.
            try write(entry, to: transcript)
            return transcript
        } catch {
            try? removeIfPresent(staged)
            if let audio { try? removeIfPresent(audio) }
            try? removeIfPresent(transcript)
            throw error
        }
    }

    private static func transcode(
        _ source: URL, to destination: URL, cancellation: HistoryCancellation
    ) throws {
        let input = try AVAudioFile(
            forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = input.processingFormat
        guard input.length > 0, format.sampleRate.isFinite, format.sampleRate > 0,
            format.channelCount > 0,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: HistoryFormat.chunkFrames)
        else {
            throw SpeechError.invalidAudio
        }
        // Let the native encoder choose a supported bitrate for this sample
        // rate/channel layout. A fixed 64 kbit/s fails for 16 kHz mono AAC.
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        var output: AVAudioFile? = try AVAudioFile(
            forWriting: destination, settings: settings,
            commonFormat: .pcmFormatFloat32, interleaved: false)
        defer { output = nil }
        while input.framePosition < input.length {
            try cancellation.check()
            try input.read(into: buffer, frameCount: HistoryFormat.chunkFrames)
            guard buffer.frameLength > 0 else { throw SpeechError.invalidAudio }
            try output?.write(from: buffer)
        }
        // Releasing the writer finalizes the M4A container before atomic publish.
        output = nil
    }

    private static func read(_ url: URL, in directory: URL) throws -> Entry {
        try validate(url, in: directory)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Entry.self, from: Data(contentsOf: url))
    }
    private static func audioURL(_ entry: Entry, in directory: URL) throws -> URL? {
        guard let name = entry.audioFile else { return nil }
        let result = directory.appendingPathComponent(name).standardizedFileURL
        guard !name.isEmpty, !name.contains("/"), isDirectChild(result, in: directory) else {
            throw SpeechError.invalidAudio
        }
        return result
    }
    private static func validate(_ url: URL, in directory: URL) throws {
        guard isDirectChild(url, in: directory),
            url.pathExtension == HistoryFormat.transcriptExtension
        else { throw SpeechError.invalidAudio }
    }
    private static func isDirectChild(_ url: URL, in directory: URL) -> Bool {
        let root = directory.resolvingSymlinksInPath().standardizedFileURL.path
        // Accept equivalent /var and /private/var paths, but reject a file
        // symlink inside history that actually points outside that directory.
        let lexicalParent = url.standardizedFileURL.deletingLastPathComponent()
            .resolvingSymlinksInPath().path
        let resolvedParent = url.resolvingSymlinksInPath().standardizedFileURL
            .deletingLastPathComponent().path
        return lexicalParent == root && resolvedParent == root
    }
    private static func write(_ entry: Entry, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(entry).write(to: url, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: HistoryFormat.filePermissions], ofItemAtPath: url.path)
    }
    private static func discard(_ url: URL, in directory: URL) throws {
        try validate(url, in: directory)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let entry = try read(url, in: directory)
        if let audio = try audioURL(entry, in: directory) { try removeIfPresent(audio) }
        try removeIfPresent(url)
    }
    private static func removeIfPresent(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) } catch let error as NSError
            where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError
        { return }
    }
}

private extension DictationHistory.Entry {
    func validate(_ result: SpeakerDiarization) throws {
        let continuations = max(0, min(meeting?.continuationCount ?? 0, 100_000))
        try result.validate(duration: duration, speakerLimit: 8 * (1 + continuations))
    }
}
