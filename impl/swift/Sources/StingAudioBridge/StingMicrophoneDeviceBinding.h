#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>

// Keep the default AVAudioEngine route untouched. A different microphone may
// be input-only, so its HAL unit must not require an output stream when binding
// CurrentDevice. The setter parameter lets headless checks exercise failures
// and ordering without opening a physical device.
static inline OSStatus StingBindMicrophoneDevice(
    AudioUnit unit, AudioDeviceID device, AudioDeviceID defaultInput,
    OSStatus (*setProperty)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement,
                            const void *, UInt32)) {
    if (device == defaultInput) {
        return noErr;
    }
    if (!unit) {
        return kAudio_ParamError;
    }
    UInt32 enabled = 1;
    OSStatus status = setProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input,
                                  1, &enabled, sizeof(enabled));
    if (status != noErr) {
        return status;
    }
    enabled = 0;
    status = setProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output,
                         0, &enabled, sizeof(enabled));
    if (status != noErr) {
        return status;
    }
    return setProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                       0, &device, sizeof(device));
}
