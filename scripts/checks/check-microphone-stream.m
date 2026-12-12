// Headless PCM conversion, wire encoding, queue wraparound and backpressure.
// Include the implementation to exercise its private producer and writer.
// The private implementation is not a public, nullability-annotated header.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#import "../../impl/swift/Sources/StingAudioBridge/StingAudioBridge.m"
#pragma clang diagnostic pop
#include <assert.h>
#include <unistd.h>

static AVAudioPCMBuffer *MakeBuffer(BOOL interleaved, UInt32 frames) {
    AVAudioFormat *format = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                             sampleRate:48000
                                                               channels:2
                                                            interleaved:interleaved];
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:frames];
    buffer.frameLength = frames;
    AudioBufferList *audio = buffer.mutableAudioBufferList;
    for (UInt32 frame = 0; frame < frames; frame++) {
        if (interleaved) {
            float *samples = audio->mBuffers[0].mData;
            samples[frame * 2] = frame == 0 ? NAN : 0.25f;
            samples[frame * 2 + 1] = 0.75f;
        } else {
            ((float *)audio->mBuffers[0].mData)[frame] = frame == 0 ? NAN : 0.25f;
            ((float *)audio->mBuffers[1].mData)[frame] = 0.75f;
        }
    }
    return buffer;
}

static void ReadSamples(FILE *file, UInt32 expectedFrames) {
    UInt32 received = 0;
    while (received < expectedFrames) {
        uint8_t kind;
        uint32_t length;
        uint64_t rate;
        assert(fread(&kind, sizeof(kind), 1, file) == 1 && kind == StingMicrophoneFrameSamples);
        assert(fread(&length, sizeof(length), 1, file) == 1);
        length = CFSwapInt32LittleToHost(length);
        assert(length >= 8 && length <= 8 + StingStreamFrames * 4);
        assert(fread(&rate, sizeof(rate), 1, file) == 1);
        const uint8_t expectedRate[] = {0, 0, 0, 0, 0, 0x70, 0xe7, 0x40};
        assert(memcmp(&rate, expectedRate, sizeof(rate)) == 0);
        for (UInt32 frame = 0; frame < (length - 8) / 4; frame++) {
            uint32_t sample;
            assert(fread(&sample, sizeof(sample), 1, file) == 1);
            const uint8_t firstSample[] = {0, 0, 0xc0, 0x3e};
            const uint8_t otherSample[] = {0, 0, 0, 0x3f};
            assert(memcmp(&sample, received == 0 ? firstSample : otherSample, sizeof(sample)) == 0);
            received++;
        }
    }
    assert(received == expectedFrames);
}

int main(void) {
    @autoreleasepool {
        FILE *file = tmpfile();
        assert(file);
        int originalOutput = dup(STDOUT_FILENO);
        assert(originalOutput >= 0 && dup2(fileno(file), STDOUT_FILENO) >= 0);
        StingMicrophoneStream *stream = StingCreateMicrophoneStream();
        for (int pass = 0; pass < 100; pass++) {
            UInt32 frames = pass == 0 ? 70000 : 16;
            StingEnqueueMicrophoneSamples(stream, MakeBuffer(pass % 2 == 0, frames));
            StingDrainMicrophoneStream(stream);
        }
        // The stop acknowledgement must follow all queued samples.
        StingWriteMicrophoneFrame(StingMicrophoneFrameStopped, NULL, 0);
        assert(dup2(originalOutput, STDOUT_FILENO) >= 0);
        close(originalOutput);
        rewind(file);
        for (int pass = 0; pass < 100; pass++) {
            ReadSamples(file, pass == 0 ? 70000 : 16);
        }
        uint8_t stopped[5];
        assert(fread(stopped, sizeof(stopped), 1, file) == 1);
        assert(stopped[0] == StingMicrophoneFrameStopped);
        assert(stopped[1] == 0 && stopped[2] == 0 && stopped[3] == 0 && stopped[4] == 0);
        assert(fgetc(file) == EOF);
        fclose(file);

        // A stalled consumer has bounded capacity and an explicit failure.
        StingMicrophoneStream *blocked = calloc(1, sizeof(*blocked));
        atomic_init(&blocked->produced, 0);
        atomic_init(&blocked->consumed, 0);
        atomic_init(&blocked->failed, false);
        blocked->ready = dispatch_semaphore_create(0);
        AVAudioPCMBuffer *buffer = MakeBuffer(NO, 16);
        for (int slot = 0; slot < StingStreamSlots; slot++) {
            StingEnqueueMicrophoneSamples(blocked, buffer);
        }
        assert(!atomic_load(&blocked->failed));
        StingEnqueueMicrophoneSamples(blocked, buffer);
        assert(atomic_load(&blocked->failed));
        assert(atomic_load(&blocked->produced) == StingStreamSlots);
        puts("Passed microphone stream: planar/interleaved PCM, NaN filtering, 70,000-frame chunking, "
             "little-endian payloads, queue wraparound, stop ordering and bounded overflow.");
    }
    return 0;
}
