#include "eq.h"

#include <math.h>
#include <string.h>

// Classic Winamp 2 band centres, in Hz.
const float eq_freqs[EQ_BANDS] = { 60, 170, 310, 600, 1000, 3000, 6000, 12000, 14000, 16000 };

// One octave-ish per band. The top three bands sit close together; that is the
// Winamp layout, kept on purpose.
#define EQ_Q 1.2f

// Added to the filter input so IIR tails never decay into denormals, which are very
// slow on the ARM11 VFP. -400 dBFS: far below anything audible.
#define ANTI_DENORMAL 1e-20f

static void compute(eq_t *eq) {
    for (int b = 0; b < EQ_BANDS; b++) {
        float db = eq->gain_db[b];
        float f = eq_freqs[b];
        if (fabsf(db) < 0.05f || f >= 0.45f * eq->rate) {
            eq->active[b] = 0;
            continue;
        }
        float A = powf(10.0f, db / 40.0f);
        float w0 = 2.0f * (float)M_PI * f / eq->rate;
        float cw = cosf(w0);
        float alpha = sinf(w0) / (2.0f * EQ_Q);
        float a0 = 1.0f + alpha / A;
        eq_coef *c = &eq->coef[b];
        c->b0 = (1.0f + alpha * A) / a0;
        c->b1 = (-2.0f * cw) / a0;
        c->b2 = (1.0f - alpha * A) / a0;
        c->a1 = (-2.0f * cw) / a0;
        c->a2 = (1.0f - alpha / A) / a0;
        if (!eq->active[b]) {
            // Band switching on: start from silence, not from stale history.
            memset(&eq->st[0][b], 0, sizeof(eq_state));
            memset(&eq->st[1][b], 0, sizeof(eq_state));
        }
        eq->active[b] = 1;
    }
    eq->preamp = powf(10.0f, eq->preamp_db / 20.0f);
}

void eq_init(eq_t *eq, float sample_rate) {
    memset(eq, 0, sizeof(*eq));
    eq->rate = sample_rate;
    eq->enabled = 1;
    compute(eq);
}

static float clampdb(float db) {
    return db > EQ_MAX_DB ? EQ_MAX_DB : (db < -EQ_MAX_DB ? -EQ_MAX_DB : db);
}

void eq_set_band(eq_t *eq, int band, float db) {
    if (band < 0 || band >= EQ_BANDS) return;
    eq->gain_db[band] = clampdb(db);
    eq->dirty = 1;
}

void eq_set_preamp(eq_t *eq, float db) {
    eq->preamp_db = clampdb(db);
    eq->dirty = 1;
}

void eq_reset_state(eq_t *eq) {
    memset(eq->st, 0, sizeof(eq->st));
}

void eq_process_s16(eq_t *eq, int16_t *s, int frames) {
    if (eq->dirty) {
        // A slider moved: rebuild coefficients once per buffer. A change that lands
        // mid-copy can cost one buffer of slightly wrong gain; no lock on the audio thread.
        eq->dirty = 0;
        compute(eq);
    }
    if (!eq->enabled) return;

    int bands[EQ_BANDS], n = 0;
    for (int b = 0; b < EQ_BANDS; b++)
        if (eq->active[b]) bands[n++] = b;
    float pre = eq->preamp;
    if (n == 0 && pre == 1.0f) return;

    for (int ch = 0; ch < 2; ch++) {
        int16_t *p = s + ch;
        for (int i = 0; i < frames; i++, p += 2) {
            float x = (float)*p * pre;
            for (int k = 0; k < n; k++) {
                int b = bands[k];
                eq_coef *c = &eq->coef[b];
                eq_state *z = &eq->st[ch][b];
                float in = x + ANTI_DENORMAL;
                float y = c->b0 * in + c->b1 * z->x1 + c->b2 * z->x2 - c->a1 * z->y1 - c->a2 * z->y2;
                z->x2 = z->x1; z->x1 = in;
                z->y2 = z->y1; z->y1 = y;
                x = y;
            }
            // Saturate rather than wrap: wrapping a boosted peak gives loud clicks.
            if (x > 32767.0f) x = 32767.0f;
            else if (x < -32768.0f) x = -32768.0f;
            *p = (int16_t)lrintf(x);
        }
    }
}
