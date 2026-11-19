import Foundation
import Testing
import StingSpeech

struct MicrophoneWireTests {
    private func frame(_ kind: UInt8, _ payload: Data = Data()) -> Data {
        var size = UInt32(payload.count).littleEndian
        var result = Data([kind])
        withUnsafeBytes(of: &size) { result.append(contentsOf: $0) }
        result.append(payload)
        return result
    }
    private func payload(rate: Double, samples: [Float] = []) -> Data {
        var bits = rate.bitPattern.littleEndian
        var result = withUnsafeBytes(of: &bits) { Data($0) }
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { result.append(contentsOf: $0) }
        }
        return result
    }
    @Test func fragmentedAudioAndControlMessagesStayOrdered() throws {
        let stream =
            frame(1, payload(rate: 48000)) + frame(3)
            + frame(2, payload(rate: 48000, samples: [0.1, -0.2, 0.3])) + frame(4)
        var decoder = MicrophoneWireDecoder(), events: [MicrophoneWireEvent] = []
        for byte in stream { events += try decoder.append(Data([byte])) }
        #expect(events.count == 4 && !decoder.hasIncompleteMessage)
        guard case .prepared(let rate) = events[0], case .started = events[1],
            case .samples(let recording) = events[2], case .stopped = events[3]
        else {
            Issue.record("Incorrect event sequence")
            return
        }
        #expect(rate == 48000 && recording.sampleRate == 48000)
        #expect(recording.samples == [0.1, -0.2, 0.3])
    }
    @Test func corruptAndOversizedFramesAreRejected() {
        for data in [
            frame(0), frame(6), frame(99), frame(3, Data([0])), frame(1, payload(rate: .nan)),
            frame(2, Data(repeating: 0, count: 9)), Data([2, 255, 255, 255, 127]),
        ] {
            var decoder = MicrophoneWireDecoder()
            #expect(throws: (any Error).self) { try decoder.append(data) }
        }
    }
    @Test func partialFramesAndErrorsAreExplicit() throws {
        var decoder = MicrophoneWireDecoder()
        #expect(try decoder.append(Data([1, 8, 0])).isEmpty)
        #expect(decoder.hasIncompleteMessage)
        var errors = MicrophoneWireDecoder()
        let events = try errors.append(frame(5, Data("Input unavailable".utf8)))
        guard case .failure(let message) = events.first else {
            Issue.record("Missing error")
            return
        }
        #expect(message == "Input unavailable")
    }
}
