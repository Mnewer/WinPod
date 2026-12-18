// Host test for src/eq.c. Build and run: make test
// Expected gains come from the definition of a peaking filter: at its centre frequency
// the gain equals the band's dB setting; far from it the gain is ~0 dB.
#include "../src/eq.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#define RATE 44100
#define FRAMES (RATE / 2)

static int failures = 0;

// Gain in dB of a sine at `freq` through `eq`, measured on the second half (after settling).
static double gain_db(eq_t *eq, double freq, double amp) {
    int16_t *buf = malloc(sizeof(int16_t) * 2 * FRAMES);
    for (int i = 0; i < FRAMES; i++) {
        int16_t v = (int16_t)lrint(amp * sin(2 * M_PI * freq * i / RATE));
        buf[2 * i] = v;
        buf[2 * i + 1] = v;
    }
    eq_reset_state(eq);
    eq_process_s16(eq, buf, FRAMES);
    double in = 0, out = 0;
    for (int i = FRAMES / 2; i < FRAMES; i++) {
        double x = amp * sin(2 * M_PI * freq * i / RATE);
        in += x * x;
        out += (double)buf[2 * i] * buf[2 * i];
    }
    free(buf);
    return 10 * log10(out / in);
}

static void expect(const char *what, double got, double want, double tol) {
    int ok = fabs(got - want) <= tol;
    printf("%-4s %-46s got %+7.2f dB, want %+6.2f ± %.2f\n", ok ? "ok" : "FAIL", what, got, want, tol);
    if (!ok) failures++;
}

int main(void) {
    eq_t eq;

    eq_init(&eq, RATE);
    expect("flat EQ leaves 1 kHz unchanged", gain_db(&eq, 1000, 8000), 0, 0.05);

    eq_set_band(&eq, 4, 12);  // 1 kHz band +12 dB
    expect("+12 dB at 1 kHz band centre", gain_db(&eq, 1000, 2000), 12, 0.3);
    expect("1 kHz boost barely touches 60 Hz", gain_db(&eq, 60, 2000), 0, 0.5);

    eq_init(&eq, RATE);
    eq_set_band(&eq, 0, -12);  // 60 Hz band -12 dB
    expect("-12 dB at 60 Hz band centre", gain_db(&eq, 60, 8000), -12, 0.3);
    expect("60 Hz cut barely touches 6 kHz", gain_db(&eq, 6000, 8000), 0, 0.5);

    eq_init(&eq, RATE);
    eq_set_preamp(&eq, -6);
    expect("preamp -6 dB", gain_db(&eq, 1000, 8000), -6, 0.05);

    eq_init(&eq, RATE);
    eq_set_band(&eq, 4, 12);
    eq.enabled = 0;
    expect("disabled EQ is bypassed", gain_db(&eq, 1000, 2000), 0, 0.05);

    eq_init(&eq, RATE);
    eq_set_band(&eq, 4, 30);  // out of range: clamped to EQ_MAX_DB
    expect("gain clamps to +12 dB", gain_db(&eq, 1000, 2000), 12, 0.3);

    // A full-scale tone boosted +12 dB must saturate, never wrap around.
    eq_init(&eq, RATE);
    eq_set_band(&eq, 4, 12);
    int16_t s[2 * 64];
    for (int i = 0; i < 64; i++) s[2 * i] = s[2 * i + 1] = 30000;
    eq_process_s16(&eq, s, 64);
    int wrapped = 0;
    for (int i = 0; i < 128; i++) if (s[i] < 0) wrapped = 1;
    printf("%-4s %-46s\n", wrapped ? "FAIL" : "ok", "boosted full-scale DC saturates, no wrap");
    failures += wrapped;

    printf("%s: %d failure(s)\n", failures ? "FAILED" : "PASSED", failures);
    return failures ? 1 : 0;
}
