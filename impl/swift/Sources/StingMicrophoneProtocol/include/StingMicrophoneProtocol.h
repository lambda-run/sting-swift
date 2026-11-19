#ifndef STING_MICROPHONE_PROTOCOL_H
#define STING_MICROPHONE_PROTOCOL_H

// Stable child-process frame tags; payload length is a little-endian uint32.
typedef enum {
    StingMicrophoneFramePrepared = 1,
    StingMicrophoneFrameSamples = 2,
    StingMicrophoneFrameStarted = 3,
    StingMicrophoneFrameStopped = 4,
    StingMicrophoneFrameFailure = 5
} StingMicrophoneFrameKind;

enum {
    StingMicrophoneFrameHeaderBytes = 5,
    StingMicrophoneRateBytes = 8,
    StingMicrophoneSampleBytes = 4,
    StingMicrophoneMaximumPayloadBytes = 1048576
};

#endif
