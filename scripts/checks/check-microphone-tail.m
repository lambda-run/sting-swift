// Regression: queued audio at stop must arrive before the stop acknowledgement.
// Uses the real capture delegate and PCM conversion, without opening hardware.
#import "StingAudioBridge.h"
#import <CoreMedia/CoreMedia.h>
#include <assert.h>

@interface TailSession : NSObject
@property(nonatomic, copy) void (^duringStop)(void);
@property NSUInteger starts;
@property NSUInteger stops;
- (void)startRunning;
- (void)stopRunning;
- (BOOL)isRunning;
@end
@implementation TailSession
- (void)startRunning {
    self.starts++;
}
- (void)stopRunning {
    self.stops++;
    if (_duringStop) {
        _duringStop();
    }
}
- (BOOL)isRunning {
    return YES;
}
@end

@interface StingMicrophoneInput (TailCheck)
- (void)captureOutput:(AVCaptureOutput *)output
    didOutputSampleBuffer:(CMSampleBufferRef)buffer
           fromConnection:(AVCaptureConnection *)connection;
@end

int main(void) {
    @autoreleasepool {
        AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:16000 channels:1];
        CMAudioFormatDescriptionRef description = NULL;
        assert(CMAudioFormatDescriptionCreate(kCFAllocatorDefault, format.streamDescription, 0, NULL, 0, NULL,
                                              NULL, &description) == noErr);
        float samples[16];
        for (int i = 0; i < 16; i++) {
            samples[i] = 0.25f;
        }
        CMBlockBufferRef block = NULL;
        assert(CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, NULL, sizeof(samples),
                                                  kCFAllocatorDefault, NULL, 0, sizeof(samples), 0,
                                                  &block) == kCMBlockBufferNoErr);
        assert(CMBlockBufferReplaceDataBytes(samples, block, 0, sizeof(samples)) == kCMBlockBufferNoErr);
        CMSampleBufferRef buffer = NULL;
        assert(CMAudioSampleBufferCreateReadyWithPacketDescriptions(kCFAllocatorDefault, block, description,
                                                                    16, kCMTimeZero, NULL, &buffer) == noErr);

        StingMicrophoneInput *input = [StingMicrophoneInput new];
        TailSession *session = [TailSession new];
        dispatch_queue_t queue = dispatch_queue_create("microphone.tail.check", DISPATCH_QUEUE_SERIAL);
        [input setValue:session forKey:@"session"];
        [input setValue:queue forKey:@"queue"];
        __block NSUInteger received = 0;
        NSError *error = nil;
        assert([input
            startWithBlock:^(AVAudioPCMBuffer *pcm) {
              assert(pcm.frameLength == 16);
              assert(pcm.floatChannelData[0][15] == 0.25f);
              received++;
            }
                     error:&error]);
        assert([input
            startWithBlock:^(AVAudioPCMBuffer *pcm) {
              assert(0 && "A repeated start replaced the active callback");
            }
                     error:&error]);
        assert(session.starts == 1);
        session.duringStop = ^{
          dispatch_sync(queue, ^{
            [input captureOutput:nil didOutputSampleBuffer:buffer fromConnection:nil];
          });
          dispatch_async(queue, ^{
            [input captureOutput:nil didOutputSampleBuffer:buffer fromConnection:nil];
          });
        };
        [input stop];
        if (received != 2) {
            fprintf(stderr, "Stop discarded final queued PCM: received %lu of 2 buffers\n",
                    (unsigned long)received);
            return 1;
        }
        session.duringStop = nil;
        dispatch_sync(queue, ^{
          [input captureOutput:nil didOutputSampleBuffer:buffer fromConnection:nil];
        });
        assert(received == 2 && "Audio arrived after stop completed");
        [input stop];
        assert(session.stops == 1);
        assert([input
            startWithBlock:^(AVAudioPCMBuffer *pcm) {
              received++;
            }
                     error:&error]);
        dispatch_sync(queue, ^{
          [input captureOutput:nil didOutputSampleBuffer:buffer fromConnection:nil];
        });
        [input stop];
        assert(received == 3 && session.starts == 2 && session.stops == 2);
        CFRelease(buffer);
        CFRelease(block);
        CFRelease(description);
        puts("Passed microphone tail: in-flight and queued PCM drain before stop; late callbacks are "
             "rejected.");
    }
    return 0;
}
