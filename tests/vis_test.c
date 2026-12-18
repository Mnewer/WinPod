// Host test for src/vis.c (make test). Expected values come from the signal: a sine of
// known level and frequency, not from the analyser's own formulas.
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "../src/vis.h"

static int fails;
static void check(int ok, const char *what) {
    printf("%s  %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) fails++;
}

static int16_t buf[VIS_FFT * 2];
static void sine(float hz, float amp) {
    for (int i = 0; i < VIS_FFT; i++) {
        int16_t v = (int16_t)lrintf(amp * 32767 * sinf(2 * (float)M_PI * hz * i / 44100));
        buf[2 * i] = buf[2 * i + 1] = v;
    }
}
static int bar_of(float hz) {
    for (int i = 0; i < VIS_BARS; i++) {
        float lo, hi;
        vis_band(i, &lo, &hi);
        if (hz >= lo && hz < hi) return i;
    }
    return -1;
}
static int argmax(const uint8_t *b) {
    int m = 0;
    for (int i = 1; i < VIS_BARS; i++) if (b[i] > b[m]) m = i;
    return m;
}

int main(void) {
    uint8_t o[VIS_BARS];
    float lo, hi;
    vis_band(0, &lo, &hi);
    check(fabsf(lo - 50) < 0.01f, "first band starts at 50 Hz");
    vis_band(VIS_BARS - 1, &lo, &hi);
    check(fabsf(hi - 16000) < 1, "last band ends at 16 kHz");

    memset(buf, 0, sizeof buf);
    vis_analyze(buf, 44100, o);
    int sum = 0;
    for (int i = 0; i < VIS_BARS; i++) sum += o[i];
    check(sum == 0, "silence draws nothing");

    sine(1000, 1.0f);
    vis_analyze(buf, 44100, o);
    printf("      1 kHz full scale: bar %d of expected %d, height %d\n", argmax(o), bar_of(1000), o[bar_of(1000)]);
    check(argmax(o) == bar_of(1000), "1 kHz tops the bar that holds 1 kHz");
    check(o[bar_of(1000)] >= 15, "full-scale sine fills its bar");
    check(o[bar_of(8000)] <= 4, "1 kHz leaves the 8 kHz bar low");

    sine(1000, 0.0631f);   // -24 dB
    vis_analyze(buf, 44100, o);
    printf("      1 kHz at -24 dB: height %d\n", o[bar_of(1000)]);
    check(o[bar_of(1000)] >= 7 && o[bar_of(1000)] <= 9, "-24 dB is half height (48 dB range)");

    sine(8000, 0.5f);
    vis_analyze(buf, 44100, o);
    check(argmax(o) == bar_of(8000), "8 kHz tops the bar that holds 8 kHz");

    vis_state v;
    memset(&v, 0, sizeof v);
    uint8_t t[VIS_BARS] = {0}, bars[VIS_BARS], peaks[VIS_BARS];
    t[0] = 16;
    vis_step(&v, t, bars, peaks);
    check(bars[0] == 16 && peaks[0] == 16, "a bar rises at once");
    t[0] = 0;
    for (int i = 0; i < 4; i++) vis_step(&v, t, bars, peaks);
    check(bars[0] == 12, "a bar falls 1 px a frame");
    check(peaks[0] == 16, "the peak holds");
    for (int i = 0; i < 40; i++) vis_step(&v, t, bars, peaks);
    check(bars[0] == 0 && peaks[0] < 16, "then both fall");

    printf("%s\n", fails ? "FAILED" : "ALL PASS");
    return fails != 0;
}
