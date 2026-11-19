// Opt-in hardware check: pass the Core Audio input device ID.
// Records for half a second, discards all audio, and reports buffer counts.
#import "StingAudioBridge.h"
#import <Foundation/Foundation.h>
#include <stdatomic.h>
static atomic_uint buffers;
static float peak;
static int runProbe(const char *deviceID) {
 @autoreleasepool {
  if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] != AVAuthorizationStatusAuthorized) return 3;
  fprintf(stderr,"Microphone authorization status: %ld\n",(long)[AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio]);
  CFAbsoluteTime began=CFAbsoluteTimeGetCurrent();
  NSError *error=nil;
  StingMicrophoneInput *input=[[StingMicrophoneInput alloc] initWithDeviceID:(AudioDeviceID)strtoul(deviceID,NULL,10) error:&error];
  fprintf(stderr,"Prepare completed in %.3fs: %s\n",CFAbsoluteTimeGetCurrent()-began,error ? error.description.UTF8String:"OK");
  if (!input) return 1;
  atomic_init(&buffers,0);
  BOOL started=[input startWithBlock:^(AVAudioPCMBuffer *buffer) { if (buffer.floatChannelData) {
    UInt32 count=buffer.frameLength * (buffer.format.isInterleaved ? buffer.format.channelCount:1);
    for (UInt32 i=0;i<count;i++) peak=fmaxf(peak,fabsf(buffer.floatChannelData[0][i]));
   }
   if (atomic_fetch_add(&buffers,1)==0) fprintf(stderr,"First audio buffer after %.3fs\n",CFAbsoluteTimeGetCurrent()-began); } error:&error];
  fprintf(stderr,"Start returned in %.3fs, success %d, buffers %u, error %s\n",CFAbsoluteTimeGetCurrent()-began,started,atomic_load(&buffers),error ? error.description.UTF8String:"none");
  if (started) [NSThread sleepForTimeInterval:0.5];
  [input stop];
  fprintf(stderr,"Stopped; received %u buffers; peak %.6f; audio discarded.\n",atomic_load(&buffers),peak);
  if (!started || atomic_load(&buffers)==0) return 1;
 }
 return 0;
}

static atomic_bool finished;
static atomic_int result;
int main(int argc,const char **argv) {
 @autoreleasepool {
  if (argc!=2) return 2;
  atomic_init(&finished,false); atomic_init(&result,2);
  // Match the app: hardware startup runs off the main thread while the main
  // run loop remains available to AVFoundation's session machinery.
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
   atomic_store(&result,runProbe(argv[1]));
   atomic_store(&finished,true);
  });
  NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:5];
  while (!atomic_load(&finished) && [deadline timeIntervalSinceNow]>0) {
   [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
  }
  return atomic_load(&result);
 }
}
