#import "WPPlayer.h"
#include <mach/mach_time.h>
#include "vis.h"

NSString *const WPPlayerTrackFinished = @"WPPlayerTrackFinished";

#define RATE 44100.0
#define CHANNELS 2
#define BYTES_PER_FRAME (2 * CHANNELS)
#define BUFFERS 3
// 8192 frames = 186 ms per buffer, 557 ms queued. Large on purpose: the ARM11 is slow
// and a short queue underruns when the UI thread is busy.
#define FRAMES_PER_BUFFER 8192
// One spectrum per 1024 frames (23 ms); 64 of them cover 1.5 s, more than the 0.56 s
// of audio that is queued ahead of what is heard.
#define VIS_STEP 1024
#define VIS_RING 64

@interface WPPlayer ()
- (void)fill:(AudioQueueBufferRef)buf;
- (void)clearSpectra;
- (SInt64)playingFrame;
@end

static void outputCallback(void *user, AudioQueueRef q, AudioQueueBufferRef buf) {
    [(WPPlayer *)user fill:buf];
}

static double ticksToSeconds(uint64_t t) {
    static mach_timebase_info_data_t tb;
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (double)t * tb.numer / tb.denom / 1e9;
}

@implementation WPPlayer {
    AudioQueueRef queue;
    AudioQueueBufferRef buffers[BUFFERS];
    ExtAudioFileRef file;
    SInt64 totalFrames;
    volatile SInt64 framesRead;
    volatile BOOL atEnd;
    BOOL playing, paused;
    unsigned generation;  // bumped by playFile:/stop/seekTo: so a stale end-of-file is ignored
    Float64 srcRate;
    int kbps, khz, channels;
    float volume;
    volatile float gainL, gainR;  // balance, applied on the audio thread
    // Load accounting, written on the audio thread.
    volatile uint64_t decodeTicks, eqTicks, visTicks;
    // Spectra by the frame they end at, written on the audio thread, read on the main one.
    uint8_t visRing[VIS_RING][VIS_BARS];
    volatile SInt64 visFrame[VIS_RING];
    unsigned visNext;
    SInt64 queueBase;   // frame at which the queue's sample time was 0
    SInt64 clockFrame;  // last distinct queue clock reading, -1 for none
    uint64_t clockHost; // mach time when it was read
    unsigned clockChanges;
    volatile SInt64 loadFrames;
}

+ (void)initialize {
    // MediaPlayback: keeps playing with the screen locked and ignores the silent switch.
    static BOOL done = NO;
    if (done) return;
    done = YES;
    AudioSessionInitialize(NULL, NULL, NULL, NULL);
    UInt32 category = kAudioSessionCategory_MediaPlayback;
    AudioSessionSetProperty(kAudioSessionProperty_AudioCategory, sizeof(category), &category);
    AudioSessionSetActive(true);
}

- (id)init {
    if ((self = [super init])) {
        eq_init(&eq, RATE);
        volume = 1;
        gainL = gainR = 1;
    }
    return self;
}

- (void)dealloc {
    [self stop];
    [super dealloc];
}

- (BOOL)playFile:(NSString *)path {
    [self stop];
    generation++;

    NSURL *url = [NSURL fileURLWithPath:path];
    if (ExtAudioFileOpenURL((CFURLRef)url, &file) != noErr) {
        file = NULL;
        return NO;
    }

    AudioStreamBasicDescription src;
    UInt32 size = sizeof(src);
    ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &src);
    SInt64 srcFrames = 0;
    size = sizeof(srcFrames);
    ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &size, &srcFrames);
    totalFrames = src.mSampleRate > 0 ? (SInt64)(srcFrames * RATE / src.mSampleRate) : 0;
    srcRate = src.mSampleRate;
    khz = (int)(src.mSampleRate / 1000 + 0.5);
    channels = (int)src.mChannelsPerFrame;
    unsigned long long bytes = [[[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL] fileSize];
    // The bit rate the file declares (320 for a 320 kbps MP3). The size-based average
    // counts ID3 tags and cover art too, which showed 322: only a fallback.
    AudioFileID af = NULL;
    UInt32 bitRate = 0;
    size = sizeof(af);
    if (ExtAudioFileGetProperty(file, kExtAudioFileProperty_AudioFile, &size, &af) == noErr && af) {
        size = sizeof(bitRate);
        if (AudioFileGetProperty(af, kAudioFilePropertyBitRate, &size, &bitRate) != noErr) bitRate = 0;
    }
    if (bitRate > 0) kbps = (int)((bitRate + 500) / 1000);
    else kbps = totalFrames > 0 ? (int)(bytes * 8 / (totalFrames / RATE) / 1000 + 0.5) : 0;

    // The client format makes ExtAudioFile decode, resample and up-mix for us.
    AudioStreamBasicDescription pcm;
    memset(&pcm, 0, sizeof(pcm));
    pcm.mSampleRate = RATE;
    pcm.mFormatID = kAudioFormatLinearPCM;
    pcm.mFormatFlags = kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked;
    pcm.mChannelsPerFrame = CHANNELS;
    pcm.mBitsPerChannel = 16;
    pcm.mBytesPerFrame = BYTES_PER_FRAME;
    pcm.mFramesPerPacket = 1;
    pcm.mBytesPerPacket = BYTES_PER_FRAME;
    if (ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, sizeof(pcm), &pcm) != noErr ||
        AudioQueueNewOutput(&pcm, outputCallback, self, NULL, kCFRunLoopCommonModes, 0, &queue) != noErr) {
        [self stop];
        return NO;
    }

    AudioQueueSetParameter(queue, kAudioQueueParam_Volume, volume);
    framesRead = 0;
    queueBase = 0;
    [self clearSpectra];
    atEnd = NO;
    eq_reset_state(&eq);
    for (int i = 0; i < BUFFERS; i++) {
        AudioQueueAllocateBuffer(queue, FRAMES_PER_BUFFER * BYTES_PER_FRAME, &buffers[i]);
        [self fill:buffers[i]];
    }
    if (AudioQueueStart(queue, NULL) != noErr) {
        [self stop];
        return NO;
    }
    playing = YES;
    paused = NO;
    return YES;
}

// Runs on the AudioQueue thread (and once per buffer from playFile:).
- (void)fill:(AudioQueueBufferRef)buf {
    if (atEnd || file == NULL) return;

    UInt32 frames = FRAMES_PER_BUFFER;
    AudioBufferList list;
    list.mNumberBuffers = 1;
    list.mBuffers[0].mNumberChannels = CHANNELS;
    list.mBuffers[0].mDataByteSize = FRAMES_PER_BUFFER * BYTES_PER_FRAME;
    list.mBuffers[0].mData = buf->mAudioData;

    uint64_t t0 = mach_absolute_time();
    OSStatus err = ExtAudioFileRead(file, &frames, &list);
    uint64_t t1 = mach_absolute_time();
    if (err != noErr || frames == 0) {
        atEnd = YES;
        // Let queued audio finish, then report the end on the main thread.
        AudioQueueStop(queue, false);
        // The AudioQueue thread has no autorelease pool; without one the NSNumber leaks
        // (syslog: "_NSAutoreleaseNoPool ... just leaking").
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        [self performSelectorOnMainThread:@selector(finished:) withObject:[NSNumber numberWithUnsignedInt:generation] waitUntilDone:NO];
        [pool drain];
        return;
    }
    eq_process_s16(&eq, (int16_t *)buf->mAudioData, (int)frames);
    float gl = gainL, gr = gainR;
    if (gl != 1 || gr != 1) {
        int16_t *s = (int16_t *)buf->mAudioData;
        for (UInt32 i = 0; i < frames; i++) {
            s[2 * i] = (int16_t)(s[2 * i] * gl);
            s[2 * i + 1] = (int16_t)(s[2 * i + 1] * gr);
        }
    }
    uint64_t t2 = mach_absolute_time();

    // Spectrum of what will be heard, EQ and balance included.
    const int16_t *pcm = (const int16_t *)buf->mAudioData;
    for (UInt32 end = VIS_STEP; end <= frames; end += VIS_STEP) {
        unsigned slot = visNext++ % VIS_RING;
        vis_analyze(pcm + (end - VIS_FFT) * 2, RATE, visRing[slot]);
        visFrame[slot] = framesRead + end;
    }
    uint64_t t3 = mach_absolute_time();

    decodeTicks += t1 - t0;
    eqTicks += t2 - t1;
    visTicks += t3 - t2;
    loadFrames += frames;
    framesRead += frames;

    buf->mAudioDataByteSize = frames * BYTES_PER_FRAME;
    AudioQueueEnqueueBuffer(queue, buf, 0, NULL);
}

- (void)finished:(NSNumber *)gen {
    if ([gen unsignedIntValue] != generation) return;  // stopped or a newer track started
    [self stop];
    [[NSNotificationCenter defaultCenter] postNotificationName:WPPlayerTrackFinished object:self];
}

- (void)pause {
    if (playing && !paused) {
        AudioQueuePause(queue);
        paused = YES;
    }
}

- (void)resume {
    if (playing && paused) {
        AudioQueueStart(queue, NULL);
        paused = NO;
    }
}

- (void)stop {
    generation++;
    if (queue) {
        atEnd = YES;  // stops fill: from enqueueing more
        AudioQueueStop(queue, true);
        AudioQueueDispose(queue, true);
        queue = NULL;
    }
    if (file) {
        ExtAudioFileDispose(file);
        file = NULL;
    }
    playing = paused = NO;
}

- (void)seekTo:(double)seconds {
    if (!playing || !file) return;
    double len = totalFrames / RATE;
    if (seconds < 0) seconds = 0;
    if (seconds > len - 0.5) seconds = len > 0.5 ? len - 0.5 : 0;
    generation++;   // ignore an end-of-file report from before the seek
    atEnd = YES;    // fill: enqueues nothing while the queue is flushed
    AudioQueueStop(queue, true);
    // ExtAudioFileSeek counts frames at the file's own sample rate, not the client rate.
    ExtAudioFileSeek(file, (SInt64)(seconds * srcRate));
    framesRead = (SInt64)(seconds * RATE);
    queueBase = framesRead;   // AudioQueueStop resets the queue's sample time
    [self clearSpectra];
    atEnd = NO;
    eq_reset_state(&eq);
    for (int i = 0; i < BUFFERS; i++) [self fill:buffers[i]];
    if (!paused) AudioQueueStart(queue, NULL);
}

- (void)setVolume:(float)v {
    volume = v < 0 ? 0 : v > 1 ? 1 : v;
    if (queue) AudioQueueSetParameter(queue, kAudioQueueParam_Volume, volume);
}

- (void)setBalance:(float)b {
    if (b < -1) b = -1;
    if (b > 1) b = 1;
    gainL = b > 0 ? 1 - b : 1;
    gainR = b < 0 ? 1 + b : 1;
}

- (int)kbps { return file ? kbps : 0; }
- (int)khz { return file ? khz : 0; }
- (int)channels { return file ? channels : 0; }

- (BOOL)isPlaying { return playing; }
- (BOOL)isPaused { return paused; }
- (double)duration { return totalFrames / RATE; }

- (void)clearSpectra {
    for (int i = 0; i < VIS_RING; i++) visFrame[i] = -1;
    clockFrame = -1;
}

// Frame being heard now: the queue's own clock, or -1 if it has none yet.
- (SInt64)playingFrame {
    if (!queue || !playing) return -1;
    AudioTimeStamp ts;
    if (AudioQueueGetCurrentTime(queue, NULL, &ts, NULL) != noErr || !(ts.mFlags & kAudioTimeStampSampleTimeValid))
        return -1;
    SInt64 raw = queueBase + (SInt64)ts.mSampleTime;
    uint64_t now = mach_absolute_time();
    if (raw != clockFrame) {
        clockFrame = raw;
        clockHost = now;
        clockChanges++;
    }
    if (paused) return raw;
    // The queue clock may move in steps; between steps, count on with the host clock,
    // at most one buffer ahead of the last reading.
    SInt64 f = raw + (SInt64)(ticksToSeconds(now - clockHost) * RATE);
    return f > raw + FRAMES_PER_BUFFER ? raw + FRAMES_PER_BUFFER : f;
}

- (unsigned)takeClockChanges {
    unsigned n = clockChanges;
    clockChanges = 0;
    return n;
}

- (double)currentTime {
    SInt64 f = [self playingFrame];
    // Fallback: frames read run ~0.5 s ahead of what is heard (the queued buffers).
    double t = (f >= 0 ? f : framesRead - (double)FRAMES_PER_BUFFER * (BUFFERS - 1)) / RATE;
    return t < 0 ? 0 : t;
}

- (BOOL)spectrum:(uint8_t *)out {
    SInt64 now = [self playingFrame], best = -1;
    int slot = -1;
    if (now < 0) return NO;
    for (int i = 0; i < VIS_RING; i++) {
        SInt64 f = visFrame[i];
        if (f >= 0 && f <= now + VIS_STEP / 2 && f > best) { best = f; slot = i; }
    }
    if (slot < 0) return NO;
    memcpy(out, visRing[slot], VIS_BARS);
    return YES;
}

- (double)takeVisLoad {
    double audio = loadFrames / RATE;
    double v = audio > 0 ? ticksToSeconds(visTicks) / audio : 0;
    visTicks = 0;
    return v;
}

- (void)takeLoadDecode:(double *)decode eq:(double *)eqLoad {
    double audio = loadFrames / RATE;
    *decode = audio > 0 ? ticksToSeconds(decodeTicks) / audio : 0;
    *eqLoad = audio > 0 ? ticksToSeconds(eqTicks) / audio : 0;
    decodeTicks = eqTicks = 0;
    loadFrames = 0;
}

@end
