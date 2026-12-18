#include "vis.h"
#include <math.h>

#define LO_HZ 50.0f
#define HI_HZ 16000.0f
// 0 dB is a full-scale sine; the box shows the top 48 dB of that, 3 dB a pixel.
#define RANGE_DB 48.0f

void vis_band(int i, float *lo, float *hi) {
    float r = HI_HZ / LO_HZ;
    *lo = LO_HZ * powf(r, (float)i / VIS_BARS);
    *hi = LO_HZ * powf(r, (float)(i + 1) / VIS_BARS);
}

// In-place radix-2 FFT of n complex values (n a power of two).
static void fft(float *re, float *im, int n) {
    for (int i = 1, j = 0; i < n; i++) {
        int bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j |= bit;
        if (i < j) {
            float t = re[i]; re[i] = re[j]; re[j] = t;
            t = im[i]; im[i] = im[j]; im[j] = t;
        }
    }
    for (int len = 2; len <= n; len <<= 1) {
        float ang = -2 * (float)M_PI / len;
        float wr = cosf(ang), wi = sinf(ang);
        for (int i = 0; i < n; i += len) {
            float cr = 1, ci = 0;
            for (int k = 0; k < len / 2; k++) {
                int a = i + k, b = a + len / 2;
                float tr = re[b] * cr - im[b] * ci, ti = re[b] * ci + im[b] * cr;
                re[b] = re[a] - tr; im[b] = im[a] - ti;
                re[a] += tr; im[a] += ti;
                float ncr = cr * wr - ci * wi;
                ci = cr * wi + ci * wr;
                cr = ncr;
            }
        }
    }
}

void vis_analyze(const int16_t *s, float rate, uint8_t out[VIS_BARS]) {
    static float win[VIS_FFT];
    static int ready;
    if (!ready) {   // Hann window; its sum is VIS_FFT / 2
        for (int i = 0; i < VIS_FFT; i++) win[i] = 0.5f - 0.5f * cosf(2 * (float)M_PI * i / (VIS_FFT - 1));
        ready = 1;
    }
    float re[VIS_FFT], im[VIS_FFT];
    for (int i = 0; i < VIS_FFT; i++) {
        re[i] = (s[2 * i] + s[2 * i + 1]) * (0.5f / 32768.0f) * win[i];
        im[i] = 0;
    }
    fft(re, im, VIS_FFT);

    float hz_per_bin = rate / VIS_FFT;
    for (int b = 0; b < VIS_BARS; b++) {
        float lo, hi;
        vis_band(b, &lo, &hi);
        // Bin k sits at k * hz_per_bin; it belongs to the band that holds that frequency.
        int k0 = (int)ceilf(lo / hz_per_bin), k1 = (int)ceilf(hi / hz_per_bin);
        if (k0 < 1) k0 = 1;          // bin 0 is DC, not sound
        if (k1 <= k0) k1 = k0 + 1;   // low bands are narrower than one bin (86 Hz)
        if (k1 > VIS_FFT / 2) k1 = VIS_FFT / 2;
        float mag = 0;   // the strongest bin, so one tone fills its bar
        for (int k = k0; k < k1; k++) {
            float m = re[k] * re[k] + im[k] * im[k];
            if (m > mag) mag = m;
        }
        // A full-scale sine peaks at amplitude * (window sum) / 2 = VIS_FFT / 4.
        float amp = sqrtf(mag) / (VIS_FFT / 4.0f);
        float db = amp > 1e-9f ? 20 * log10f(amp) : -200;
        float h = (db + RANGE_DB) / RANGE_DB * VIS_HEIGHT;
        out[b] = (uint8_t)(h < 0 ? 0 : h > VIS_HEIGHT ? VIS_HEIGHT : h + 0.5f);
    }
}

void vis_step(vis_state *v, const uint8_t target[VIS_BARS], uint8_t bars[VIS_BARS], uint8_t peaks[VIS_BARS]) {
    for (int i = 0; i < VIS_BARS; i++) {
        float t = target[i];
        v->bar[i] = t > v->bar[i] ? t : v->bar[i] - 1.0f;      // fall 1 px a frame
        if (v->bar[i] < 0) v->bar[i] = 0;
        if (v->bar[i] >= v->peak[i]) {
            v->peak[i] = v->bar[i];
            v->hold[i] = 12;                                  // hold about 0.6 s at 20 fps
        } else if (v->hold[i] > 0) {
            v->hold[i]--;
        } else {
            v->peak[i] -= 0.5f;
            if (v->peak[i] < 0) v->peak[i] = 0;
        }
        bars[i] = (uint8_t)(v->bar[i] + 0.5f);
        peaks[i] = (uint8_t)(v->peak[i] + 0.5f);
    }
}
