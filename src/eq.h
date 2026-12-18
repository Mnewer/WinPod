// 10-band graphic equalizer with preamp, for interleaved 16-bit stereo.
// Own implementation: peaking biquads from the RBJ Audio EQ Cookbook.
// Band centres follow the classic Winamp 2 equalizer layout.
#ifndef WINPOD_EQ_H
#define WINPOD_EQ_H

#include <stdint.h>

#define EQ_BANDS 10
#define EQ_MAX_DB 12.0f   // slider range is -EQ_MAX_DB .. +EQ_MAX_DB

typedef struct { float b0, b1, b2, a1, a2; } eq_coef;
typedef struct { float x1, x2, y1, y2; } eq_state;

typedef struct {
    float rate;
    int enabled;
    // Written by the UI thread, read by the audio thread at the next buffer.
    float gain_db[EQ_BANDS];
    float preamp_db;
    volatile int dirty;
    // Audio-thread only.
    eq_coef coef[EQ_BANDS];
    int active[EQ_BANDS];      // band skipped when its gain is 0 dB or above Nyquist
    float preamp;
    eq_state st[2][EQ_BANDS];  // [channel][band]
} eq_t;

extern const float eq_freqs[EQ_BANDS];

void eq_init(eq_t *eq, float sample_rate);
void eq_set_band(eq_t *eq, int band, float db);   // UI thread
void eq_set_preamp(eq_t *eq, float db);            // UI thread
void eq_reset_state(eq_t *eq);                     // call between tracks
void eq_process_s16(eq_t *eq, int16_t *samples, int frames);  // audio thread

#endif
