import Foundation
import AVFoundation
import Testing
import StingSpeech
import StingProtocol
import StingRender

struct VoiceAndConfirmationTests {
    @Test func captureCopiesEveryCommonPCMFormatAndInterleaving() throws {
        for formatKind in [AVAudioCommonFormat.pcmFormatFloat32,.pcmFormatFloat64,.pcmFormatInt16,.pcmFormatInt32] {
            for interleaved in [false,true] {
                let format=try #require(AVAudioFormat(commonFormat:formatKind,sampleRate:48_000,channels:2,interleaved:interleaved))
                let buffer=try #require(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4))
                buffer.frameLength=4
                let buffers=UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
                for channel in 0..<2 {
                    let data=try #require(buffers[interleaved ? 0:channel].mData)
                    for frame in 0..<4 {
                        let index=interleaved ? frame*2+channel:frame
                        let value=channel==0 ? 0.25:0.75
                        switch formatKind {
                        case .pcmFormatFloat32:data.assumingMemoryBound(to:Float.self)[index]=Float(value)
                        case .pcmFormatFloat64:data.assumingMemoryBound(to:Double.self)[index]=value
                        case .pcmFormatInt16:data.assumingMemoryBound(to:Int16.self)[index]=Int16(value*32768)
                        case .pcmFormatInt32:data.assumingMemoryBound(to:Int32.self)[index]=Int32(value*2147483648)
                        default:break
                        }
                    }
                }
                let mono=try #require(PCMRecording.copyMonoSamples(from:buffer))
                #expect(mono.count==4)
                #expect(mono.allSatisfy { abs($0-0.5)<0.0001 })
            }
        }
    }

    @Test func captureDistinguishesSilenceMissingBuffersAndShortHolds() {
        let empty=PCMRecording(samples:[],sampleRate:16_000)
        #expect(AudioCaptureResult(recording:empty,elapsed:0.1,receivedBuffers:0).health == .tooShort)
        #expect(AudioCaptureResult(recording:empty,elapsed:3,receivedBuffers:0).health == .noInput)
        #expect(AudioCaptureResult(recording:empty,elapsed:3,receivedBuffers:0,unsupportedBuffers:4).health == .unsupportedFormat)
        let silence=PCMRecording(samples:Array(repeating:0,count:16_000),sampleRate:16_000)
        #expect(AudioCaptureResult(recording:silence,elapsed:1,receivedBuffers:16).health == .silent)
        let audible=PCMRecording(samples:Array(repeating:0.05,count:16_000),sampleRate:16_000)
        #expect(AudioCaptureResult(recording:audible,elapsed:1,receivedBuffers:16).health == .ready)
    }

    @Test func compactVoiceOverlayUsesRealLevelsOnly() {
        let quiet=VoiceOverlayLayout().draw(.listening(Array(repeating:0,count:20)))
        let loud=VoiceOverlayLayout().draw(.listening(Array(repeating:0.8,count:20)))
        #expect(loud.width==300 && loud.height==52)
        #expect(loud.width*loud.height < 460*86/2)
        func bars(_ list:DisplayList)->[Double] { list.commands.compactMap { if case .rounded(let rect,_,_)=$0 { return rect.height }; return nil } }
        #expect(bars(quiet).allSatisfy { $0==2 })
        #expect(bars(loud).allSatisfy { $0>20 })
        #expect(bars(VoiceOverlayLayout().draw(.working("Transcribing…"))).isEmpty)
    }

    @Test func confirmationKeysAreScopedRemappableAndEscapeAlwaysCancels() throws {
        let registry=try CommandRegistry(definitions:CommandRegistry.catalog)
        #expect(registry.resolve("y",scope:.normal)==nil)
        #expect(registry.resolve("y",scope:.confirmation)=="confirmYes")
        let remapped=try registry.applying(KeymapDocument(bindings:["confirmYes":"a","confirmNo":"b"]))
        let keys=ConfirmationKeys(affirmative:1,negative:0,affirmativeKey:remapped.binding(for:"confirmYes"),negativeKey:remapped.binding(for:"confirmNo"))
        #expect(keys.choice(for:"A")==1)
        #expect(keys.choice(for:"b")==0)
        #expect(keys.choice(for:"y")==nil)
        #expect(keys.choice(for:"a",modified:true)==nil)
        #expect(keys.choice(for:"\u{1b}")==0)
        let disabled=ConfirmationKeys(affirmative:1,negative:0,affirmativeKey:nil,negativeKey:nil)
        #expect(disabled.choice(for:"y")==nil)
        #expect(disabled.choice(for:"\u{1b}")==0)
    }

    @Test func glassLeavesVisibleBackdropAndRespectsReduceTransparency() {
        var appearance=Appearance(); appearance.glass=true
        let backdrop=appearance.resolve(.background,reduceTransparency:false).a
        let pane=appearance.resolve(.panel,reduceTransparency:false).a
        #expect(1-(1-backdrop)*(1-pane)<0.95)
        #expect(appearance.resolve(.panel,reduceTransparency:true).a==1)
        #expect(!appearance.usesGlass(reduceTransparency:true))
        appearance.glass=false
        #expect(appearance.resolve(.background,reduceTransparency:false).a==1)
    }

    @Test func removalCardSeparatesItemFromConsequences() {
        let command=ResourceNode(id:"cmd",title:"what is this",content:.process(command:"what is this"),status:.failed)
        let output=ResourceNode(id:"output",parentID:"cmd",title:"Output",content:.note(body:"No such file"))
        let prompt=RemovalPrompt(node:command,snapshot:WorkspaceSnapshot(nodes:[command,output]))
        #expect(prompt.title=="Remove command?")
        #expect(prompt.itemTitle=="what is this")
        #expect(prompt.itemDetail=="1 item inside")
        #expect(!prompt.consequence.contains(command.title))
        #expect(!prompt.consequence.contains("Running"))
    }
}
