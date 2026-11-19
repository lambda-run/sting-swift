#import "StingAudioBridge.h"
#import "StingMicrophoneDeviceBinding.h"
#import "StingMicrophoneProtocol.h"
#include <math.h>
#import <os/log.h>
#include <stdatomic.h>

static void StingCaptureDiagnostic(AudioDeviceID device, const char *stage, CFAbsoluteTime began,
                                   NSError *error) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      log = os_log_create("run.lambda.sting.prototype", "dictation");
    });
    os_log_with_type(log, OS_LOG_TYPE_DEFAULT,
                     "Capture device %{public}u: %{public}s after %.3fs; %{public}@", device, stage,
                     CFAbsoluteTimeGetCurrent() - began, error ? error.description : @"");
}

static NSString *const StingMicrophoneErrorDomain = @"run.lambda.sting.microphone";
typedef NS_ENUM(NSInteger, StingMicrophoneError) {
    StingMicrophoneUnavailable = 1,
    StingMicrophoneRouteChanged = 2,
    StingMicrophoneStartFailed = 3,
    StingMicrophoneDeviceUnavailable = 4,
    StingMicrophoneConfigurationFailed = 5,
    StingMicrophoneCaptureStartFailed = 6,
    StingMicrophonePreparationFailed = 7,
};

@interface StingMicrophoneInput () <AVCaptureAudioDataOutputSampleBufferDelegate> {
    AVCaptureSession *_session;
    AVCaptureAudioDataOutput *_output;
    dispatch_queue_t _queue;
    void (^_block)(AVAudioPCMBuffer *);
    atomic_bool _accepting;
    atomic_bool _reportedBuffer;
    AudioDeviceID _deviceID;
    CFAbsoluteTime _began;
    id _runtimeErrorObserver;
    AVAudioPCMBuffer *_pcmBuffer;
}
- (void)close;
@end

static const void *StingCaptureQueueKey = &StingCaptureQueueKey;

@implementation StingMicrophoneInput
- (instancetype)initWithDeviceID:(AudioDeviceID)deviceID error:(NSError **)error {
    self = [super init];
    if (!self) {
        return nil;
    }
    _deviceID = deviceID;
    _began = CFAbsoluteTimeGetCurrent();
    StingCaptureDiagnostic(deviceID, "resolve-device.begin", _began, nil);
    atomic_init(&_accepting, false);
    atomic_init(&_reportedBuffer, false);
    AudioObjectPropertyAddress address = {kAudioDevicePropertyDeviceUID, kAudioObjectPropertyScopeGlobal,
                                          kAudioObjectPropertyElementMain};
    CFStringRef uid = NULL;
    UInt32 size = sizeof(uid);
    OSStatus status = AudioObjectGetPropertyData(deviceID, &address, 0, NULL, &size, &uid);
    StingCaptureDiagnostic(deviceID, "device-uid.ready", _began, nil);
    NSString *identifier = CFBridgingRelease(uid);
    AVCaptureDevice *device =
        status == noErr && identifier ? [AVCaptureDevice deviceWithUniqueID:identifier] : nil;
    StingCaptureDiagnostic(deviceID, "resolve-device.end", _began, nil);
    if (!device) {
        if (error) {
            *error = [NSError
                errorWithDomain:StingMicrophoneErrorDomain
                           code:StingMicrophoneDeviceUnavailable
                       userInfo:@{NSLocalizedDescriptionKey : @"The selected microphone is unavailable."}];
        }
        return nil;
    }
    StingCaptureDiagnostic(deviceID, "create-input.begin", _began, nil);
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:error];
    StingCaptureDiagnostic(deviceID, "create-input.end", _began, input ? nil : (error ? *error : nil));
    if (!input) {
        return nil;
    }
    _session = [AVCaptureSession new];
    CFAbsoluteTime began = _began;
    _runtimeErrorObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:AVCaptureSessionRuntimeErrorNotification
                    object:_session
                     queue:nil
                usingBlock:^(NSNotification *note) {
                  StingCaptureDiagnostic(deviceID, "runtime-error", began,
                                         note.userInfo[AVCaptureSessionErrorKey]);
                }];
    _output = [AVCaptureAudioDataOutput new];
    _output.audioSettings = @{
        AVFormatIDKey : @(kAudioFormatLinearPCM),
        AVLinearPCMIsFloatKey : @YES,
        AVLinearPCMBitDepthKey : @32,
        AVLinearPCMIsNonInterleaved : @YES
    };
    _queue = dispatch_queue_create("run.lambda.sting.microphone.samples", DISPATCH_QUEUE_SERIAL);
    dispatch_queue_set_specific(_queue, StingCaptureQueueKey, (__bridge void *)self, NULL);
    [_output setSampleBufferDelegate:self queue:_queue];
    StingCaptureDiagnostic(deviceID, "configure.begin", _began, nil);
    [_session beginConfiguration];
    if (![_session canAddInput:input] || ![_session canAddOutput:_output]) {
        [_session commitConfiguration];
        if (error) {
            *error = [NSError
                errorWithDomain:StingMicrophoneErrorDomain
                           code:StingMicrophoneConfigurationFailed
                       userInfo:@{
                           NSLocalizedDescriptionKey : @"The selected microphone could not be configured."
                       }];
        }
        return nil;
    }
    [_session addInput:input];
    [_session addOutput:_output];
    [_session commitConfiguration];
    StingCaptureDiagnostic(deviceID, "configure.end", _began, nil);
    address.mSelector = kAudioDevicePropertyNominalSampleRate;
    size = sizeof(_sampleRate);
    status = AudioObjectGetPropertyData(deviceID, &address, 0, NULL, &size, &_sampleRate);
    if (status != noErr || !isfinite(_sampleRate) || _sampleRate <= 0) {
        if (error) {
            *error = status != noErr
                         ? [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil]
                         : [NSError errorWithDomain:StingMicrophoneErrorDomain
                                               code:StingMicrophoneUnavailable
                                           userInfo:@{
                                               NSLocalizedDescriptionKey :
                                                   @"The microphone reported an invalid sample rate."
                                           }];
        }
        return nil;
    }
    return self;
}
- (BOOL)startWithBlock:(void (^)(AVAudioPCMBuffer *))block error:(NSError **)error {
    if (_running) {
        return YES;
    }
    // All previous delegate callbacks have drained before stop returns.
    _block = [block copy];
    _began = CFAbsoluteTimeGetCurrent();
    atomic_store(&_reportedBuffer, false);
    atomic_store(&_accepting, true);
    StingCaptureDiagnostic(_deviceID, "start-running.begin", _began, nil);
    [_session startRunning];
    _running = _session.isRunning;
    StingCaptureDiagnostic(_deviceID, _running ? "start-running.ready" : "start-running.failed", _began, nil);
    if (!_running) {
        atomic_store(&_accepting, false);
        if (error) {
            *error = [NSError
                errorWithDomain:StingMicrophoneErrorDomain
                           code:StingMicrophoneCaptureStartFailed
                       userInfo:@{NSLocalizedDescriptionKey : @"The selected microphone could not start."}];
        }
    }
    return _running;
}
- (void)captureOutput:(AVCaptureOutput *)output
    didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
           fromConnection:(AVCaptureConnection *)connection {
    if (!atomic_load(&_accepting)) {
        return;
    }
    CMAudioFormatDescriptionRef description = CMSampleBufferGetFormatDescription(sampleBuffer);
    const AudioStreamBasicDescription *format =
        description ? CMAudioFormatDescriptionGetStreamBasicDescription(description) : NULL;
    CMItemCount frames = CMSampleBufferGetNumSamples(sampleBuffer);
    if (!format || frames <= 0 || frames > INT32_MAX) {
        return;
    }
    // Reuse storage on the serial delegate queue; only a route/size change allocates.
    if (!_pcmBuffer || _pcmBuffer.frameCapacity < frames ||
        memcmp(_pcmBuffer.format.streamDescription, format, sizeof(*format)) != 0) {
        AVAudioFormat *pcmFormat = [[AVAudioFormat alloc] initWithStreamDescription:format];
        if (!pcmFormat) {
            return;
        }
        _pcmBuffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:pcmFormat
                                                   frameCapacity:(AVAudioFrameCount)frames];
    }
    AVAudioPCMBuffer *buffer = _pcmBuffer;
    if (!buffer) {
        return;
    }
    buffer.frameLength = (AVAudioFrameCount)frames;
    if (CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, 0, (int32_t)frames,
                                                     buffer.mutableAudioBufferList) == noErr &&
        atomic_load(&_accepting)) {
        if (!atomic_exchange(&_reportedBuffer, true)) {
            StingCaptureDiagnostic(_deviceID, "first-pcm-buffer", _began, nil);
        }
        _block(buffer);
    }
}
- (void)stop {
    if (!_running) {
        return;
    }
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    StingCaptureDiagnostic(_deviceID, "stop.begin", began, nil);
    [_session stopRunning];
    // stopRunning ends production, but the serial delegate queue may still
    // contain the last buffers. Keep accepting until those reach the stream.
    if (_queue && dispatch_get_specific(StingCaptureQueueKey) != (__bridge void *)self) {
        dispatch_sync(_queue, ^{
                      });
    }
    atomic_store(&_accepting, false);
    _running = NO;
    _block = nil;
    StingCaptureDiagnostic(_deviceID, "stop.end", began, nil);
}
- (void)close {
    if (!_session) {
        return;
    }
    [self stop];
    if (_runtimeErrorObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_runtimeErrorObserver];
        _runtimeErrorObserver = nil;
    }
    [_output setSampleBufferDelegate:nil queue:NULL];
    _output = nil;
    _session = nil;
}
- (void)dealloc {
    [self close];
}
@end

static void StingWriteMicrophoneFrame(StingMicrophoneFrameKind kind, const void *bytes, uint32_t length) {
    uint8_t tag = (uint8_t)kind;
    uint32_t size = CFSwapInt32HostToLittle(length);
    flockfile(stdout);
    BOOL ok = fwrite(&tag, 1, 1, stdout) == 1 && fwrite(&size, 4, 1, stdout) == 1;
    if (ok && length) {
        ok = fwrite(bytes, 1, length, stdout) == length;
    }
    if (ok) {
        ok = fflush(stdout) == 0;
    }
    funlockfile(stdout);
    if (!ok) {
        _Exit(0);
    }
}

static uint64_t StingLittleEndianRate(double value) {
    uint64_t bits;
    memcpy(&bits, &value, sizeof(bits));
    return CFSwapInt64HostToLittle(bits);
}

static uint32_t StingLittleEndianSample(float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof(bits));
    return CFSwapInt32HostToLittle(bits);
}

// One producer (the serial capture queue or engine tap), one pipe writer.
// Slots remain owned by the writer until fwrite completes. Backpressure never
// blocks capture: exhausted capacity is reported as a failure, not lost audio.
enum { StingStreamFrames = 4096, StingStreamSlots = 64 };
typedef struct {
    uint32_t length;
    uint64_t rate;
    uint32_t samples[StingStreamFrames];
} StingMicrophonePacket;
typedef struct {
    atomic_uint_fast64_t produced;
    atomic_uint_fast64_t consumed;
    atomic_bool failed;
    dispatch_semaphore_t ready;
    dispatch_semaphore_t drained;
    StingMicrophonePacket packets[StingStreamSlots];
} StingMicrophoneStream;

static StingMicrophoneStream *StingCreateMicrophoneStream(void) {
    StingMicrophoneStream *stream = calloc(1, sizeof(*stream));
    if (!stream) {
        _Exit(1);
    }
    atomic_init(&stream->produced, 0);
    atomic_init(&stream->consumed, 0);
    atomic_init(&stream->failed, false);
    stream->ready = dispatch_semaphore_create(0);
    stream->drained = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      for (;;) {
          dispatch_semaphore_wait(stream->ready, DISPATCH_TIME_FOREVER);
          if (atomic_load(&stream->failed)) {
              const char message[] =
                  "Microphone stream failed: invalid PCM or output backlog exceeded capacity.";
              StingWriteMicrophoneFrame(StingMicrophoneFrameFailure, message, sizeof(message) - 1);
              _Exit(1);
          }
          uint64_t read = atomic_load(&stream->consumed);
          if (read == atomic_load(&stream->produced)) {
              continue;
          }
          StingMicrophonePacket *packet = &stream->packets[read % StingStreamSlots];
          StingWriteMicrophoneFrame(StingMicrophoneFrameSamples, &packet->rate, packet->length);
          atomic_store(&stream->consumed, read + 1);
          dispatch_semaphore_signal(stream->drained);
      }
    });
    return stream;
}

static void StingDrainMicrophoneStream(StingMicrophoneStream *stream) {
    while (atomic_load(&stream->consumed) != atomic_load(&stream->produced)) {
        dispatch_semaphore_wait(stream->drained, DISPATCH_TIME_FOREVER);
    }
}

static void StingEnqueueMicrophoneSamples(StingMicrophoneStream *stream, AVAudioPCMBuffer *buffer) {
    AVAudioFormat *format = buffer.format;
    UInt32 frames = buffer.frameLength, channels = format.channelCount;
    const AudioBufferList *audio = buffer.audioBufferList;
    BOOL interleaved = format.isInterleaved;
    double rate = format.sampleRate;
    if (!frames || !channels) {
        return;
    }
    if (format.commonFormat != AVAudioPCMFormatFloat32 || !isfinite(rate) || rate <= 0 ||
        audio->mNumberBuffers < (interleaved ? 1 : channels)) {
        goto invalid;
    }
    for (UInt32 channel = 0; channel < (interleaved ? 1 : channels); channel++) {
        const AudioBuffer *source = &audio->mBuffers[channel];
        uint64_t needed = (uint64_t)frames * sizeof(float) * (interleaved ? channels : 1);
        if (!source->mData || source->mDataByteSize < needed) {
            goto invalid;
        }
    }
    for (UInt32 offset = 0; offset < frames;) {
        uint64_t write = atomic_load(&stream->produced);
        if (write - atomic_load(&stream->consumed) == StingStreamSlots) {
            goto invalid;
        }
        UInt32 count = MIN(StingStreamFrames, frames - offset);
        StingMicrophonePacket *packet = &stream->packets[write % StingStreamSlots];
        packet->rate = StingLittleEndianRate(rate);
        packet->length = sizeof(packet->rate) + count * sizeof(packet->samples[0]);
        for (UInt32 frame = 0; frame < count; frame++) {
            double sum = 0;
            for (UInt32 channel = 0; channel < channels; channel++) {
                const float *data = audio->mBuffers[interleaved ? 0 : channel].mData;
                float value =
                    data[interleaved ? (size_t)(offset + frame) * channels + channel : offset + frame];
                sum += isfinite(value) ? value : 0;
            }
            packet->samples[frame] = StingLittleEndianSample((float)(sum / channels));
        }
        atomic_store(&stream->produced, write + 1);
        dispatch_semaphore_signal(stream->ready);
        offset += count;
    }
    return;
invalid:
    atomic_store(&stream->failed, true);
    dispatch_semaphore_signal(stream->ready);
}

static void __attribute__((noreturn)) StingRunMicrophoneBackend(AudioDeviceID device, BOOL useEngine) {
    signal(SIGPIPE, SIG_IGN);
    pid_t parent = getppid();
    if (parent <= 1) {
        _Exit(0);
    }
    dispatch_source_t __attribute__((objc_precise_lifetime)) parentWatch =
        dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)parent, DISPATCH_PROC_EXIT,
                               dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
    dispatch_source_set_event_handler(parentWatch, ^{
      // Parent pipe EOF normally performs orderly capture teardown below.
      // Give that path a chance before terminating an actually wedged owner.
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                     dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                       _Exit(0);
                     });
    });
    dispatch_resume(parentWatch);
    if (getppid() != parent) {
        _Exit(0);
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      @autoreleasepool {
          NSError *error = nil;
          StingMicrophoneInput *input = nil;
          AVAudioEngine *engine = nil;
          dispatch_group_t engineCallbacks = dispatch_group_create();
          BOOL installed = NO;
          BOOL running = NO;
          double rate = 0;
          if (useEngine) {
              CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
              StingCaptureDiagnostic(device, "engine.configure.begin", began, nil);
              @try {
                  engine = [AVAudioEngine new];
                  AudioUnit unit = engine.inputNode.audioUnit;
                  AudioObjectPropertyAddress address = {kAudioHardwarePropertyDefaultInputDevice,
                                                        kAudioObjectPropertyScopeGlobal,
                                                        kAudioObjectPropertyElementMain};
                  AudioDeviceID defaultInput = kAudioObjectUnknown;
                  UInt32 bytes = sizeof(defaultInput);
                  AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &bytes,
                                             &defaultInput);
                  // Preserve normal default-route setup. For another device,
                  // configure input-only IO before binding (the built-in mic
                  // and speaker can be separate Core Audio devices).
                  OSStatus status = StingBindMicrophoneDevice(
                      unit, device, defaultInput, AudioUnitSetProperty);
                  if (status != noErr) {
                      error = [NSError
                          errorWithDomain:NSOSStatusErrorDomain
                                     code:status
                                 userInfo:@{
                                     NSLocalizedDescriptionKey :
                                         @"The selected microphone could not be bound to the audio engine."
                                 }];
                      engine = nil;
                  } else {
                      // Query the selected hardware directly; the engine's cached
                      // bus format need not have caught up with device selection.
                      address.mSelector = kAudioDevicePropertyNominalSampleRate;
                      bytes = sizeof(rate);
                      status = AudioObjectGetPropertyData(device, &address, 0, NULL, &bytes, &rate);
                      if (status != noErr) {
                          error = [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil];
                      }
                  }
              } @catch (NSException *exception) {
                  error = [NSError errorWithDomain:StingMicrophoneErrorDomain
                                              code:StingMicrophonePreparationFailed
                                          userInfo:@{
                                              NSLocalizedDescriptionKey : exception.reason
                                                  ?: @"Audio engine preparation failed."
                                          }];
                  engine = nil;
              }
              StingCaptureDiagnostic(device, "engine.configure.end", began, error);
          } else {
              input = [[StingMicrophoneInput alloc] initWithDeviceID:device error:&error];
              rate = input.sampleRate;
          }
          if ((!input && !engine) || !isfinite(rate) || rate <= 0) {
              NSData *message = [(error.localizedDescription
                                      ?: @"Microphone unavailable") dataUsingEncoding:NSUTF8StringEncoding];
              StingWriteMicrophoneFrame(StingMicrophoneFrameFailure, message.bytes, (uint32_t)message.length);
              _Exit(1);
          }
          uint64_t wireRate = StingLittleEndianRate(rate);
          StingWriteMicrophoneFrame(StingMicrophoneFramePrepared, &wireRate, sizeof(wireRate));
          StingMicrophoneStream *stream = StingCreateMicrophoneStream();
          uint8_t command = 0;
          while (fread(&command, 1, 1, stdin) == 1) {
              if (command == 1) {
                  if (running) {
                      StingWriteMicrophoneFrame(StingMicrophoneFrameStarted, NULL, 0);
                      continue;
                  }
                  void (^samples)(AVAudioPCMBuffer *) = ^(AVAudioPCMBuffer *buffer) {
                    StingEnqueueMicrophoneSamples(stream, buffer);
                  };
                  BOOL started;
                  if (engine) {
                      CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
                      StingCaptureDiagnostic(device, "engine.start.begin", began, nil);
                      error = StingStartMicrophone(engine, ^(AVAudioPCMBuffer *buffer, AVAudioTime *time) {
                        dispatch_group_enter(engineCallbacks);
                        samples(buffer);
                        dispatch_group_leave(engineCallbacks);
                      });
                      started = error == nil;
                      installed = started;
                      StingCaptureDiagnostic(device, "engine.start.end", began, error);
                  } else {
                      started = [input startWithBlock:samples error:&error];
                  }
                  if (!started) {
                      NSData *message =
                          [(error.localizedDescription
                                ?: @"Microphone could not start") dataUsingEncoding:NSUTF8StringEncoding];
                      StingWriteMicrophoneFrame(StingMicrophoneFrameFailure, message.bytes,
                                                (uint32_t)message.length);
                      _Exit(1);
                  }
                  running = YES;
                  StingWriteMicrophoneFrame(StingMicrophoneFrameStarted, NULL, 0);
              } else if (command == 2) {
                  if (engine) {
                      [engine stop];
                      if (installed) {
                          [engine.inputNode removeTapOnBus:0];
                          installed = NO;
                      }
                      dispatch_group_wait(engineCallbacks, DISPATCH_TIME_FOREVER);
                  } else {
                      [input stop];
                  }
                  running = NO;
                  StingDrainMicrophoneStream(stream);
                  StingWriteMicrophoneFrame(StingMicrophoneFrameStopped, NULL, 0);
              } else {
                  break;
              }
          }
          if (engine) {
              [engine stop];
              if (installed) {
                  [engine.inputNode removeTapOnBus:0];
              }
              dispatch_group_wait(engineCallbacks, DISPATCH_TIME_FOREVER);
              engine = nil;
          } else {
              [input close];
              input = nil;
          }
          StingDrainMicrophoneStream(stream);
          _Exit(0);
      }
    });
    // AVFoundation may need main-run-loop services even though capture setup
    // is performed on a background thread. This process owns no app windows.
    [[NSRunLoop mainRunLoop] addPort:[NSMachPort port] forMode:NSDefaultRunLoopMode];
    while (YES) {
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate distantFuture]];
    }
}

void StingRunMicrophoneHelper(AudioDeviceID device) { StingRunMicrophoneBackend(device, NO); }
void StingRunMicrophoneEngineHelper(AudioDeviceID device) { StingRunMicrophoneBackend(device, YES); }

NSError *_Nullable StingStartMicrophone(AVAudioEngine *engine, AVAudioNodeTapBlock block) {
    BOOL installed = NO;
    NSError *failure = nil;
    @try {
        AVAudioInputNode *input = engine.inputNode;
        if (engine.isRunning) {
            return nil;
        }
        AVAudioFormat *hardware = [input outputFormatForBus:0];
        if (!isfinite(hardware.sampleRate) || hardware.sampleRate <= 0 || hardware.channelCount == 0) {
            return [NSError
                errorWithDomain:StingMicrophoneErrorDomain
                           code:StingMicrophoneUnavailable
                       userInfo:@{NSLocalizedDescriptionKey : @"The microphone is not available yet."}];
        }
        // Supplying a cached format can raise an exception if a Bluetooth
        // profile changes between format inspection and tap installation.
        [input installTapOnBus:0 bufferSize:1024 format:nil block:block];
        installed = YES;
        if ([engine startAndReturnError:&failure]) {
            return nil;
        }
    } @catch (NSException *exception) {
        failure = [NSError errorWithDomain:StingMicrophoneErrorDomain
                                      code:StingMicrophoneRouteChanged
                                  userInfo:@{
                                      NSLocalizedDescriptionKey : exception.reason
                                          ?: @"The microphone changed during startup."
                                  }];
    }
    // A failed graph is disposable. Clean up a successfully installed tap;
    // teardown must not let another hardware exception escape into Swift.
    @
    try {
        if (installed) {
            [engine.inputNode removeTapOnBus:0];
        }
        [engine stop];
    } @catch (NSException *exception) {
        // The caller discards the engine after failure.
    }
    return failure
               ?: [NSError errorWithDomain:StingMicrophoneErrorDomain
                                      code:StingMicrophoneStartFailed
                                  userInfo:@{NSLocalizedDescriptionKey : @"The microphone could not start."}];
}
