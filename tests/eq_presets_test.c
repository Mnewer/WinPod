// Host test for src/eq_presets.c:
//   xcrun clang -O2 -Wall tests/eq_presets_test.c src/eq_presets.c -o build/eq_presets_test && build/eq_presets_test
// The expected values come from Winamp's Eq.cpp: 257-byte name, 10 bands, 1 preamp,
// byte 0 = slider top (+12 dB), 63 = bottom (-12 dB).
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "../src/eq_presets.h"

static int fails;
static void check(int ok, const char *what) {
    printf("%s  %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) fails++;
}

int main(void) {
    uint8_t f[31 + 2 * 268 + 100];
    memset(f, 0, sizeof f);
    memcpy(f, "Winamp EQ library file v1.1\x1A!--", 31);
    uint8_t *a = f + 31, *b = f + 31 + 268;
    strcpy((char *)a, "Top");
    memset(a + 257, 0, 10);      // all bands at the top
    a[257 + 10] = 63;            // preamp at the bottom
    strcpy((char *)b, "Mixed");
    for (int i = 0; i < 10; i++) b[257 + i] = (uint8_t)(i * 7);
    b[257 + 10] = 31;

    eq_preset p[4];
    int n = eq_presets_parse(f, 31 + 2 * 268, p, 4);
    check(n == 2, "two presets read");
    check(strcmp(p[0].name, "Top") == 0 && strcmp(p[1].name, "Mixed") == 0, "names");
    check(fabsf(p[0].band_db[0] - 12) < 0.01f && fabsf(p[0].band_db[9] - 12) < 0.01f, "byte 0 is +12 dB");
    check(fabsf(p[0].preamp_db + 12) < 0.01f, "byte 63 is -12 dB");
    check(fabsf(p[1].preamp_db) < 0.25f, "byte 31 is about 0 dB");
    check(p[1].band_db[0] > p[1].band_db[9], "a higher byte is a lower gain");
    check(eq_presets_parse(f, 31 + 268 + 100, p, 4) == 1, "a cut-off second entry is ignored");
    check(eq_presets_parse(f, 31 + 2 * 268, p, 1) == 1, "max is respected");
    f[0] = 'X';
    check(eq_presets_parse(f, sizeof f, p, 4) == -1, "a wrong signature is refused");
    check(eq_builtin_count > 0 && strcmp(eq_builtin_presets[0].name, "Flat") == 0, "built-ins start with Flat");
    int in_range = 1;
    for (int i = 0; i < eq_builtin_count; i++)
        for (int j = 0; j < 10; j++)
            if (fabsf(eq_builtin_presets[i].band_db[j]) > 12) in_range = 0;
    check(in_range, "built-in bands within +-12 dB");
    printf("%s\n", fails ? "FAILED" : "ALL PASS");
    return fails != 0;
}
