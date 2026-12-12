// Compile with StingAudioBridge.m and -framework AVFoundation -fobjc-arc.
// Test hardware races without opening a physical microphone.
#import "StingAudioBridge.h"
#import "../../impl/swift/Sources/StingAudioBridge/StingMicrophoneDeviceBinding.h"
#include <assert.h>

static unsigned bindingCalls;
static unsigned failBindingCall;
static OSStatus CheckBindingProperty(AudioUnit unit, AudioUnitPropertyID property,
                                     AudioUnitScope scope, AudioUnitElement element,
                                     const void *value, UInt32 size) {
    assert(unit != NULL && size == sizeof(UInt32));
    bindingCalls++;
    switch (bindingCalls) {
    case 1:
        assert(property == kAudioOutputUnitProperty_EnableIO);
        assert(scope == kAudioUnitScope_Input && element == 1);
        assert(*(const UInt32 *)value == 1);
        break;
    case 2:
        assert(property == kAudioOutputUnitProperty_EnableIO);
        assert(scope == kAudioUnitScope_Output && element == 0);
        assert(*(const UInt32 *)value == 0);
        break;
    case 3:
        assert(property == kAudioOutputUnitProperty_CurrentDevice);
        assert(scope == kAudioUnitScope_Global && element == 0);
        assert(*(const AudioDeviceID *)value == 42);
        break;
    default:
        assert(false);
    }
    return bindingCalls == failBindingCall ? -1234 : noErr;
}

static void CheckDeviceBinding(void) {
    // Opaque non-null token: the fake setter never dereferences it.
    char token;
    AudioUnit unit = (AudioUnit)&token;
    assert(StingBindMicrophoneDevice(unit, 42, 42, CheckBindingProperty) == noErr);
    assert(bindingCalls == 0);
    assert(StingBindMicrophoneDevice(NULL, 42, 7, CheckBindingProperty) == kAudio_ParamError);
    assert(bindingCalls == 0);
    assert(StingBindMicrophoneDevice(unit, 42, 7, CheckBindingProperty) == noErr);
    assert(bindingCalls == 3);
    for (failBindingCall = 1; failBindingCall <= 3; failBindingCall++) {
        bindingCalls = 0;
        assert(StingBindMicrophoneDevice(unit, 42, 7, CheckBindingProperty) == -1234);
        assert(bindingCalls == failBindingCall);
    }
}

@interface FakeInput : NSObject
@property BOOL failInstall;
@property BOOL installed;
@property BOOL receivedNilFormat;
@property NSInteger removals;
@end
@implementation FakeInput
- (AVAudioFormat *)outputFormatForBus:(AVAudioNodeBus)bus {
    return [[AVAudioFormat alloc] initStandardFormatWithSampleRate:24000 channels:1];
}
- (void)installTapOnBus:(AVAudioNodeBus)bus
             bufferSize:(AVAudioFrameCount)size
                 format:(AVAudioFormat *)format
                  block:(AVAudioNodeTapBlock)block {
    self.receivedNilFormat = format == nil;
    if (self.failInstall) {
        [NSException raise:@"com.apple.coreaudio.avfaudio"
                    format:@"required condition is false: format.sampleRate == inputHWFormat.sampleRate"];
    }
    self.installed = YES;
}
- (void)removeTapOnBus:(AVAudioNodeBus)bus {
    self.removals++;
    self.installed = NO;
}
@end

@interface FakeEngine : NSObject
@property FakeInput *node;
@property BOOL failStart;
@property BOOL throwOnStart;
@property BOOL throwOnStop;
@property NSInteger stops;
@property BOOL running;
@end
@implementation FakeEngine
- (instancetype)init {
    if ((self = [super init])) {
        _node = [FakeInput new];
    }
    return self;
}
- (AVAudioInputNode *)inputNode {
    return (AVAudioInputNode *)self.node;
}
- (BOOL)startAndReturnError:(NSError **)error {
    if (self.throwOnStart) {
        [NSException raise:@"RouteChanged" format:@"Input disconnected"];
    }
    if (self.failStart) {
        *error = [NSError errorWithDomain:@"FakeAudio" code:42 userInfo:nil];
        return NO;
    }
    self.running = YES;
    return YES;
}
- (BOOL)isRunning {
    return self.running;
}
- (void)stop {
    self.stops++;
    if (self.throwOnStop) {
        [NSException raise:@"RouteChanged" format:@"Input vanished"];
    }
}
@end

int main(void) {
    @autoreleasepool {
        CheckDeviceBinding();
        AVAudioNodeTapBlock tap = ^(AVAudioPCMBuffer *buffer, AVAudioTime *time) {
        };
        FakeEngine *success = [FakeEngine new];
        assert(StingStartMicrophone((AVAudioEngine *)success, tap) == nil);
        assert(success.node.receivedNilFormat && success.node.installed);
        assert(success.stops == 0);
        assert(StingStartMicrophone((AVAudioEngine *)success, tap) == nil);
        assert(success.stops == 0 && success.node.removals == 0);

        FakeEngine *install = [FakeEngine new];
        install.node.failInstall = YES;
        NSError *failure = StingStartMicrophone((AVAudioEngine *)install, tap);
        assert(failure != nil && failure.code == 2);
        assert(install.stops == 1 && install.node.removals == 0);

        FakeEngine *start = [FakeEngine new];
        start.failStart = YES;
        failure = StingStartMicrophone((AVAudioEngine *)start, tap);
        assert([failure.domain isEqualToString:@"FakeAudio"] && failure.code == 42);
        assert(start.node.removals == 1 && start.stops == 1);

        FakeEngine *disconnected = [FakeEngine new];
        disconnected.throwOnStart = YES;
        disconnected.throwOnStop = YES;
        failure = StingStartMicrophone((AVAudioEngine *)disconnected, tap);
        assert(failure != nil && failure.code == 2);
        assert(disconnected.node.removals == 1 && disconnected.stops == 1);
        puts("Passed microphone startup checks: device binding, duplicate start and engine exception/teardown cases.");
    }
}
