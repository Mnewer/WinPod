// Audio engine: MP3 (or any Core Audio file) -> 16-bit stereo 44.1 kHz PCM ->
// equalizer -> AudioQueue. iOS 4.2.1 APIs only; manual reference counting.
#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>
#include "eq.h"

extern NSString *const WPPlayerTrackFinished;  // posted on the main thread at end of file

@interface WPPlayer : NSObject {
@public
    eq_t eq;  // shared with the audio thread; change through eq_set_* only
}
- (BOOL)playFile:(NSString *)path;
- (void)pause;
- (void)resume;
- (void)stop;
- (BOOL)isPlaying;
- (BOOL)isPaused;
- (double)currentTime;  // seconds
- (double)duration;     // seconds
- (void)seekTo:(double)seconds;
- (void)setVolume:(float)v;   // 0..1
- (void)setBalance:(float)b;  // -1 left .. 1 right
// Source file facts for the skin display, valid while a file is open.
- (int)kbps;       // average, from file size and length
- (int)khz;
- (int)channels;
// Share of real time spent decoding and equalizing since the last call, 0..1.
// 0.25 means one second of audio took 0.25 s of CPU.
// Call takeVisLoad first: takeLoadDecode:eq: resets the audio length both use.
- (double)takeVisLoad;
- (void)takeLoadDecode:(double *)decode eq:(double *)eqLoad;
// Spectrum (VIS_BARS heights) of the audio being heard now; NO when there is none.
- (BOOL)spectrum:(uint8_t *)out;
// Debug: distinct queue clock readings since the last call.
- (unsigned)takeClockChanges;
@end
