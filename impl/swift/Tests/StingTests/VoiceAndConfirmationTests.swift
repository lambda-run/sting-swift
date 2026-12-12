import Foundation
import AVFoundation
import Testing
import StingSpeech
import StingProtocol
import StingRender

struct VoiceAndConfirmationTests {
    @Test func shortDictationsSkipCleanupInEveryMode() {
        let short = Array(repeating: "word", count: 149).joined(separator: " \n")
        let long = short + "\tword"
        for mode in VoiceCleanupMode.allCases {
            #expect(!mode.shouldClean(short))
            #expect(mode.shouldClean(long) == (mode != .off))
            #expect(!mode.shouldClean("  \n\t"))
        }
    }
    @Test func externalTypingPermissionReportsBothChecksAndKeepsDraftContext() throws {
        let states: [(Bool, Bool, DictationTypingAccess, String)] = [
            (false, true, .accessibilityRequired, "Accessibility access is off"),
            (true, false, .eventPostingBlocked, "macOS is blocking typing events"),
            (true, true, .ready, "Typing access is on"),
        ]
        for (accessibility, events, expected, title) in states {
            let access = DictationTypingAccess(
                accessibilityGranted: accessibility, eventPostingGranted: events)
            #expect(access == expected)
            let frame = VoiceOverlayLayout().draw(.accessibilityPermission(access, draftKept: true))
            #expect(frame.hits.contains { $0.action == .accessibilitySettings })
            #expect(frame.hits.contains { $0.action == .accessibilityCheck })
            let status = try #require(frame.hits.first { $0.action == .feedbackStatus })
            #expect(status.accessibility.label?.hasPrefix(title) == true)
            #expect(status.value.contains("Your dictation is in a Sting draft."))
            #expect(!frame.hits.contains {
                $0.action == .microphoneRequest || $0.action == .microphoneSettings
            })
        }
        #expect(CommandRegistry.catalog.contains { $0.id == .voiceTypingAccess })
    }
    @Test func permissionTransitionsKeepGeometryAndOfferOnlyUsefulActions() {
        let states: [VoiceOverlayState] = [
            .permission, .permissionPending, .permissionDenied, .permissionRestricted,
        ]
        let frames = states.map { VoiceOverlayLayout().draw($0) }
        #expect(frames.allSatisfy { $0.width == 420 && $0.height == 164 })
        #expect(frames[0].hits.contains { $0.action == .microphoneRequest })
        #expect(
            frames.dropFirst().allSatisfy { frame in
                !frame.hits.contains { $0.action == .microphoneRequest }
            })
        #expect(frames[2].hits.contains { $0.action == .microphoneSettings })
        #expect(!frames[3].hits.contains { $0.action == .microphoneSettings })
    }
    @Test func captureCopiesEveryCommonPCMFormatAndInterleaving() throws {
        for formatKind in [
            AVAudioCommonFormat.pcmFormatFloat32, .pcmFormatFloat64, .pcmFormatInt16,
            .pcmFormatInt32,
        ] {
            for interleaved in [false, true] {
                let format = try #require(
                    AVAudioFormat(
                        commonFormat: formatKind, sampleRate: 48_000, channels: 2,
                        interleaved: interleaved))
                let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
                buffer.frameLength = 4
                let buffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
                for channel in 0..<2 {
                    let data = try #require(buffers[interleaved ? 0 : channel].mData)
                    for frame in 0..<4 {
                        let index = interleaved ? frame * 2 + channel : frame
                        let value = channel == 0 ? 0.25 : 0.75
                        switch formatKind {
                        case .pcmFormatFloat32:
                            data.assumingMemoryBound(to: Float.self)[index] = Float(value)
                        case .pcmFormatFloat64:
                            data.assumingMemoryBound(to: Double.self)[index] = value
                        case .pcmFormatInt16:
                            data.assumingMemoryBound(to: Int16.self)[index] = Int16(value * 32768)
                        case .pcmFormatInt32:
                            data.assumingMemoryBound(to: Int32.self)[index] = Int32(
                                value * 2147483648)
                        default: break
                        }
                    }
                }
                let mono = try #require(PCMRecording.copyMonoSamples(from: buffer))
                #expect(mono.count == 4)
                #expect(mono.allSatisfy { abs($0 - 0.5) < 0.0001 })
            }
        }
    }

    @Test func captureDistinguishesSilenceMissingBuffersAndShortHolds() {
        let empty = PCMRecording(samples: [], sampleRate: 16_000)
        #expect(
            AudioCaptureResult(recording: empty, elapsed: 0.1, receivedBuffers: 0).health
                == .tooShort)
        #expect(
            AudioCaptureResult(recording: empty, elapsed: 3, receivedBuffers: 0).health == .noInput)
        #expect(
            AudioCaptureResult(
                recording: empty, elapsed: 3, receivedBuffers: 0, unsupportedBuffers: 4
            ).health == .unsupportedFormat)
        let silence = PCMRecording(samples: Array(repeating: 0, count: 16_000), sampleRate: 16_000)
        #expect(
            AudioCaptureResult(recording: silence, elapsed: 1, receivedBuffers: 16).health
                == .silent)
        let audible = PCMRecording(
            samples: Array(repeating: 0.05, count: 16_000), sampleRate: 16_000)
        #expect(
            AudioCaptureResult(recording: audible, elapsed: 1, receivedBuffers: 16).health == .ready
        )
        #expect(
            AudioCaptureResult(
                recording: audible, elapsed: 1, receivedBuffers: 16, overflowed: true
            ).health == .overflow)
    }

    @Test func compactVoiceOverlayUsesRealLevelsOnly() {
        let quiet = VoiceOverlayLayout().draw(.listening(Array(repeating: 0, count: 20)))
        let loud = VoiceOverlayLayout().draw(.listening(Array(repeating: 0.8, count: 20)))
        #expect(loud.width == 400 && loud.height == 88)
        func bars(_ list: DisplayList) -> [Double] {
            list.commands.compactMap {
                if case .rounded(let rect, _, let ink) = $0, ink == .accent { return rect.height }
                return nil
            }
        }
        #expect(bars(quiet).allSatisfy { $0 == 2 })
        #expect(bars(loud).filter { $0 > 18 }.count == 20)
        #expect(quiet.hits.isEmpty && loud.hits.isEmpty)
        let live = VoiceOverlayLayout().draw(
            .transcript(String(repeating: "Hello world. ", count: 80), [0.5]))
        #expect(live.width == 400 && live.height == 232)
        #expect(live.hits.isEmpty)
    }

    @Test func meetingOverlayKeepsOnlyRecentCaptionsAndRoutesExplicitActions() throws {
        let text = "Discard this old line. " + String(repeating: "Middle of the meeting. ", count: 500)
            + "Jordan has the final draft."
        let lines = MeetingOverlay.captionLines(text)
        #expect(lines.count == 2)
        #expect(lines.last?.hasSuffix("Jordan has the final draft.") == true)
        #expect(!lines.joined().contains("Discard"))
        #expect(MeetingOverlay.captionLines(" \n ").isEmpty)

        let layout = VoiceOverlayLayout()
        let waiting = layout.draw(.meeting(.recording(lines: [], canOpenTranscript: false, delayed: false)))
        let live = layout.draw(.meeting(.recording(lines: lines, canOpenTranscript: true, delayed: false)),
            elapsedSeconds: 64)
        #expect(waiting.height == live.height)
        #expect(!waiting.hits.contains { $0.action == .meetingOpenTranscript && $0.acceptsInput })
        #expect(live.hits.contains { $0.action == .meetingOpenTranscript && $0.acceptsInput })
        #expect(live.hits.contains { $0.action == .send && $0.accessibility.label == "Stop recording" })
        let saved = layout.draw(.meeting(.saved))
        #expect(saved.hits.contains { $0.action == .meetingOpenTranscript && $0.acceptsInput })
        #expect(saved.hits.contains { $0.action == .cancel && $0.acceptsInput })
        #expect(!saved.hits.contains { $0.action == .send })
        let saving = layout.draw(.meeting(.saving))
        #expect(saving.hits.isEmpty)
        let open = try #require(live.hits.first { $0.action == .meetingOpenTranscript })
        let stop = try #require(live.hits.first { $0.action == .send })
        #expect(open.rect.x + open.rect.width <= stop.rect.x)
    }

    @Test func waitingAndTranscribingHaveExplicitAnimatedFeedback() {
        for state in [VoiceOverlayState.connecting("MacBook Pro"), .working("Transcribing…")] {
            let frame = VoiceOverlayLayout().draw(state)
            #expect(
                frame.commands.contains {
                    if case .rotatedIcon(_, .spinner, _, _) = $0 { return true }
                    return false
                })
        }
    }

    @Test func recordingTimerShowsElapsedTimeBesideDevice() {
        #expect(VoiceRecordingClock.text(0) == "0:00")
        #expect(VoiceRecordingClock.text(59.9) == "0:59")
        #expect(VoiceRecordingClock.text(65) == "1:05")
        #expect(VoiceRecordingClock.text(3601) == "1:00:01")
        #expect(VoiceRecordingClock.text(.nan) == "0:00")
        let frame = VoiceOverlayLayout().draw(
            .listening([0.5]), inputName: "MacBook Pro", elapsedSeconds: 65)
        #expect(
            frame.commands.contains {
                if case .rightText(_, "1:05", 11, .muted, true) = $0 { return true }
                return false
            })
    }

    @Test func microphoneComposerShowsInputAndGrowsWithLiveText() {
        let short = VoiceOverlayLayout().draw(
            .transcript("Hello", []), inputName: "MacBook Pro Microphone")
        let long = VoiceOverlayLayout().draw(
            .transcript(String(repeating: "More spoken words. ", count: 20), []),
            inputName: "iPhone Microphone")
        #expect(long.height > short.height)
        #expect(long.height <= 232)
        #expect(
            short.commands.contains {
                if case .text(_, let text, let size, let ink, _) = $0 {
                    return text == "MacBook Pro" && size == 11 && ink == .muted
                }
                return false
            })
        #expect(
            short.commands.contains {
                if case .text(_, let text, _, let ink, _) = $0 {
                    return text == "Hello" && ink == .muted
                }
                return false
            })
        let tail = VoiceOverlayLayout().draw(
            .transcript(String(repeating: "Earlier words. ", count: 100) + "Latest words", []))
        #expect(
            tail.commands.contains {
                if case .text(_, let text, _, _, _) = $0 { return text.contains("Latest words") }
                return false
            })
    }

    @Test func cleanupProgressIsEstimatedAndNeverClaimsCompletionEarly() {
        #expect(VoiceCleanupProgress.estimate(original: "1234567890", partial: "") == 0)
        #expect(VoiceCleanupProgress.estimate(original: "1234567890", partial: "12345") == 0.5)
        #expect(
            VoiceCleanupProgress.estimate(original: "123", partial: "Much longer output") == 0.95)
        #expect(VoiceCleanupProgress.estimate(original: "", partial: "Output").isFinite)
        let frame = VoiceOverlayLayout().draw(
            .cleaning(original: "Original words.", partial: "Cleaned words.", progress: 0.5))
        #expect(
            frame.commands.contains {
                if case .rightText(_, let text, _, _, _) = $0 { return text == "~50%" }
                return false
            })
        #expect(
            frame.commands.contains {
                if case .text(_, let text, _, _, _) = $0 { return text == "Cleaned words." }
                return false
            })
        #expect(
            frame.commands.contains {
                if case .rounded(let rect, _, let ink) = $0 {
                    return ink == .accent && rect.width == 180 && rect.y == frame.height - 22
                }
                return false
            })
        let waiting = VoiceOverlayLayout().draw(
            .cleaning(original: "Original words.", partial: "", progress: 0))
        #expect(waiting.height == frame.height)
        #expect(
            waiting.commands.contains {
                if case .text(_, let text, _, _, _) = $0 { return text == "Original words." }
                return false
            })
    }

    @Test func cleanupAnimationMovesBeforeTokensAndSmoothlyFollowsThem() {
        var animation = VoiceCleanupAnimation()
        #expect(animation.value(progress: 0, at: 0) == 0)
        let waiting = animation.value(progress: 0, at: 0.5)
        #expect(waiting > 0 && waiting < 0.12)
        let incoming = animation.value(progress: 0.8, at: 0.52)
        #expect(incoming > waiting && incoming < 0.8)
        let settled = animation.value(progress: 0.8, at: 1.5)
        #expect(settled > incoming && settled <= 0.8)
        #expect(animation.value(progress: 0.3, at: 1.6) >= settled)
        #expect(animation.value(progress: 1, at: 1.7) == 1)
        animation.reset()
        #expect(animation.value(progress: 0.5, at: 10, reduceMotion: true) == 0.5)
    }

    @Test func confirmationKeysAreScopedRemappableAndEscapeAlwaysCancels() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        #expect(registry.resolve("y", scope: .normal) == nil)
        #expect(registry.resolve("y", scope: .confirmation) == .confirmYes)
        let remapped = try registry.applying(
            KeymapDocument(bindings: ["confirmYes": "a", "confirmNo": "b"]))
        let keys = ConfirmationKeys(
            affirmative: 1, negative: 0, affirmativeKey: remapped.binding(for: .confirmYes),
            negativeKey: remapped.binding(for: .confirmNo))
        #expect(keys.choice(for: "A") == 1)
        #expect(keys.choice(for: "b") == 0)
        #expect(keys.choice(for: "y") == nil)
        #expect(keys.choice(for: "a", modified: true) == nil)
        #expect(keys.choice(for: "\u{1b}") == 0)
        let disabled = ConfirmationKeys(
            affirmative: 1, negative: 0, affirmativeKey: nil, negativeKey: nil)
        #expect(disabled.choice(for: "y") == nil)
        #expect(disabled.choice(for: "\u{1b}") == 0)
    }

    @Test func glassLeavesVisibleBackdropAndRespectsReduceTransparency() {
        var appearance = Appearance()
        appearance.glass = true
        let backdrop = appearance.resolve(.background, reduceTransparency: false).a
        let pane = appearance.resolve(.panel, reduceTransparency: false).a
        #expect(1 - (1 - backdrop) * (1 - pane) < 0.95)
        #expect(appearance.resolve(.panel, reduceTransparency: true).a == 1)
        #expect(!appearance.usesGlass(reduceTransparency: true))
        appearance.glass = false
        #expect(appearance.resolve(.background, reduceTransparency: false).a == 1)
    }

    @Test func removalCardSeparatesItemFromConsequences() {
        let command = ResourceNode(
            id: "cmd", title: "what is this", content: .process(command: "what is this"),
            status: .failed)
        let output = ResourceNode(
            id: "output", parentID: "cmd", title: "Output", content: .note(body: "No such file"))
        let prompt = RemovalPrompt(
            node: command, snapshot: WorkspaceSnapshot(nodes: [command, output]))
        #expect(prompt.title == "Remove command?")
        #expect(prompt.itemTitle == "what is this")
        #expect(prompt.itemDetail == "1 item inside")
        #expect(!prompt.consequence.contains(command.title))
        #expect(!prompt.consequence.contains("Running"))
    }
}
