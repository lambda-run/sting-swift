import Foundation
import CoreML

/// Our greedy TDT adapter for the pinned FluidInference Core ML conversion of NVIDIA Parakeet v3.
/// Model objects and decoder state never escape this actor.
public actor ParakeetTranscriber:SpeechTranscribing {
    private let directory:URL
    private var preprocessor:MLModel?, encoder:MLModel?, decoder:MLModel?, joint:MLModel?
    private var vocabulary:[String:String]=[:]
    public init(directory:URL) { self.directory=directory }
    public func prepare() throws {
        guard preprocessor==nil else { return }
        guard FileManager.default.fileExists(atPath:directory.appendingPathComponent("parakeet_vocab.json").path) else { throw SpeechError.missingModels }
        let config=MLModelConfiguration(); config.computeUnits = .cpuAndGPU
        func load(_ name:String) throws -> MLModel { try MLModel(contentsOf:directory.appendingPathComponent(name+".mlmodelc"),configuration:config) }
        let p=try load("Preprocessor"),e=try load("Encoder_v2"),d=try load("Decoder"),j=try load("JointDecision")
        vocabulary=try JSONDecoder().decode([String:String].self,from:Data(contentsOf:directory.appendingPathComponent("parakeet_vocab.json")))
        preprocessor=p; encoder=e; decoder=d; joint=j
    }
    public func transcribe(_ recording:PCMRecording) async throws -> String {
        guard recording.duration<=30.1 else { throw SpeechError.tooLong }
        try prepare(); let pcm=try recording.resampled(to:16_000)
        guard !pcm.samples.isEmpty else { return "" }
        var pieces:[String]=[]
        for start in stride(from:0,to:pcm.samples.count,by:240_000) {
            try Task.checkCancellation()
            pieces.append(try decode(Array(pcm.samples[start..<min(pcm.samples.count,start+240_000)])))
        }
        return pieces.joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
    }
    private func array(_ shape:[Int],integer:Bool=false) throws -> MLMultiArray {
        let result=try MLMultiArray(shape:shape.map(NSNumber.init),dataType:integer ? .int32:.float32)
        if integer { result.dataPointer.assumingMemoryBound(to:Int32.self).initialize(repeating:0,count:result.count) }
        else { result.dataPointer.assumingMemoryBound(to:Float.self).initialize(repeating:0,count:result.count) }
        return result
    }
    private func tensor(_ result:any MLFeatureProvider,_ name:String) throws -> MLMultiArray {
        guard let value=result.featureValue(for:name)?.multiArrayValue else { throw SpeechError.invalidModel(name) }; return value
    }
    private func predict(_ model:MLModel,_ values:[String:MLMultiArray]) throws -> any MLFeatureProvider {
        try model.prediction(from:MLDictionaryFeatureProvider(dictionary:values))
    }
    private func decode(_ samples:[Float]) throws -> String {
        let audio=try array([1,240_000]),length=try array([1],integer:true)
        samples.withUnsafeBufferPointer { audio.dataPointer.assumingMemoryBound(to:Float.self).update(from:$0.baseAddress!,count:samples.count) }
        length[0]=NSNumber(value:samples.count)
        let mel=try predict(preprocessor!,["audio_signal":audio,"audio_length":length])
        let encoded=try predict(encoder!,["mel":tensor(mel,"mel"),"mel_length":tensor(mel,"mel_length")])
        let frames=try tensor(encoded,"encoder"),frameCount=try tensor(encoded,"encoder_length")[0].intValue
        guard frames.shape.map(\.intValue)==[1,1024,188], frameCount>=0,frameCount<=188 else { throw SpeechError.invalidModel("encoder shape") }
        let blank=8192
        let targets=try array([1,1],integer:true),targetLength=try array([1],integer:true),step=try array([1,1024,1])
        targetLength[0]=1; targets[0]=NSNumber(value:blank)
        var h=try array([2,1,640]),c=try array([2,1,640])
        var prediction=try predict(decoder!,["targets":targets,"target_length":targetLength,"h_in":h,"c_in":c])
        var t=0, emittedAtFrame=0, tokens:[Int]=[]
        while t<frameCount {
            try Task.checkCancellation()
            for channel in 0..<1024 { step[channel]=frames[[0,NSNumber(value:channel),NSNumber(value:t)]] }
            let decision=try predict(joint!,["encoder_step":step,"decoder_step":tensor(prediction,"decoder")])
            let token=try tensor(decision,"token_id")[0].intValue
            let duration=try tensor(decision,"duration")[0].intValue
            guard token>=0,token<=blank,(0...4).contains(duration) else { throw SpeechError.invalidModel("TDT decision") }
            if token != blank {
                tokens.append(token); emittedAtFrame += 1
                h=try tensor(prediction,"h_out"); c=try tensor(prediction,"c_out")
                targets[0]=NSNumber(value:token)
                prediction=try predict(decoder!,["targets":targets,"target_length":targetLength,"h_in":h,"c_in":c])
            }
            let advance: Int
            if duration > 0 {
                advance = duration
            } else if token == blank || emittedAtFrame >= 10 {
                advance = 1
            } else {
                advance = 0
            }
            if advance>0 { t += advance; emittedAtFrame=0 }
        }
        return tokens.compactMap { vocabulary[String($0)] }.joined().replacingOccurrences(of:"▁",with:" ").trimmingCharacters(in:.whitespacesAndNewlines)
    }
}
