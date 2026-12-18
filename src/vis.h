// Spectrum analyser for the main window: 19 bars of 3 px with 1 px gaps across the
// 76 x 16 box at (24, 43). Own code: a 512-point FFT, log-spaced bands, and bars that
// fall and peaks that hold, as on the desktop. Plain C, host-tested in tests/vis_test.c.
#ifndef WINPOD_VIS_H
#define WINPOD_VIS_H

#include <stdint.h>

#define VIS_BARS 19
#define VIS_HEIGHT 16
#define VIS_FFT 512

// Bar heights 0..VIS_HEIGHT from the VIS_FFT stereo frames that end at s.
// rate is the sample rate in Hz.
void vis_analyze(const int16_t *s, float rate, uint8_t out[VIS_BARS]);

// Lowest and highest frequency (Hz) that bar i covers.
void vis_band(int i, float *lo, float *hi);

// Smoothing between frames: bars rise at once and fall a little per step; peaks hold for
// a moment, then fall. Call once per screen frame with the newest analysis.
typedef struct {
    float bar[VIS_BARS], peak[VIS_BARS];
    int hold[VIS_BARS];
} vis_state;
void vis_step(vis_state *v, const uint8_t target[VIS_BARS], uint8_t bars[VIS_BARS], uint8_t peaks[VIS_BARS]);

#endif
