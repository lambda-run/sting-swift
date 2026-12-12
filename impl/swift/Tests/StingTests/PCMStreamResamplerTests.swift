import Foundation
import Testing
import StingSpeech

struct PCMStreamResamplerTests {
    private func tone(_ count: Int, rate: Double) -> [Float] {
        (0..<count).map { Float(sin(Double($0) * 2 * .pi * 440 / rate)) * 0.2 }
    }

    @Test func packetBoundariesDoNotDropAudio() throws {
        for rate in [44_100.0, 48_000.0] {
            let input = tone(Int(rate * 4), rate: rate)
            let resampler = PCMStreamResampler()
            var output: [Float] = []
            for start in stride(from: 0, to: input.count, by: 1024) {
                output += try resampler.append(
                    PCMRecording(
                        samples: Array(input[start..<min(start + 1024, input.count)]),
                        sampleRate: rate))
            }
            output += try resampler.finish()
            #expect(abs(output.count - 64_000) < 16)
            #expect(output.allSatisfy { $0.isFinite })
            #expect(output.map { abs($0) }.max()! > 0.19)
        }
    }

    @Test func changedInputRatePreservesBothSidesOfTheRecording() throws {
        let resampler = PCMStreamResampler()
        var output = try resampler.append(
            PCMRecording(samples: tone(48_000, rate: 48_000), sampleRate: 48_000))
        output += try resampler.append(
            PCMRecording(samples: tone(44_100, rate: 44_100), sampleRate: 44_100))
        output += try resampler.append(
            PCMRecording(samples: tone(16_000, rate: 16_000), sampleRate: 16_000))
        output += try resampler.finish()
        #expect(abs(output.count - 48_000) < 32)
        #expect(output.prefix(8_000).contains { abs($0) > 0.19 })
        #expect(output.suffix(8_000).contains { abs($0) > 0.19 })
    }

    @Test func bluetoothProfileRateChangesPreserveAudio() throws {
        let resampler = PCMStreamResampler()
        var output: [Float] = []
        // The crash report's route changed between 48 kHz and 24 kHz.
        // Capture forwards each buffer's negotiated rate, including after recovery.
        for rate in [48_000.0, 24_000.0, 48_000.0] {
            let input = tone(Int(rate), rate: rate)
            for start in stride(from: 0, to: input.count, by: 1024) {
                output += try resampler.append(
                    PCMRecording(
                        samples: Array(input[start..<min(start + 1024, input.count)]),
                        sampleRate: rate))
            }
        }
        output += try resampler.finish()
        #expect(abs(output.count - 48_000) < 48)
        #expect(output.allSatisfy { $0.isFinite })
        for start in [0, 16_000, 32_000] {
            #expect(output[start..<(start + 8_000)].contains { abs($0) > 0.19 })
        }
    }

}
