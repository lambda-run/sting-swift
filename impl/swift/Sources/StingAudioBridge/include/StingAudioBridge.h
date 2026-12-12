#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

NS_ASSUME_NONNULL_BEGIN

/// Uses the device-negotiated tap format and translates AVFAudio exceptions
/// into errors Swift can handle. Starting a running engine is a no-op.
/// No audio is retained by this entry point.
FOUNDATION_EXPORT NSError *_Nullable StingStartMicrophone(AVAudioEngine *engine, AVAudioNodeTapBlock block);

/// Private child-process entry point. Uses framed stdout for PCM/status and
/// byte commands on stdin (1=start, 2=stop). Never creates a workspace window.
FOUNDATION_EXPORT void StingRunMicrophoneHelper(AudioDeviceID device) __attribute__((noreturn));
FOUNDATION_EXPORT void StingRunMicrophoneEngineHelper(AudioDeviceID device) __attribute__((noreturn));

/// An explicitly selected audio-only AVCaptureSession. Delivered buffers are
/// valid for the duration of the callback; consumers copy samples immediately.
/// Serialize lifecycle calls on one control queue. Repeated starts/stops are no-ops.
@interface StingMicrophoneInput : NSObject
@property(nonatomic, readonly) double sampleRate;
@property(nonatomic, readonly, getter=isRunning) BOOL running;
- (nullable instancetype)initWithDeviceID:(AudioDeviceID)device error:(NSError **)error;
- (BOOL)startWithBlock:(void (^)(AVAudioPCMBuffer *buffer))block error:(NSError **)error;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
