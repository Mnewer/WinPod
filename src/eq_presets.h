// EQ presets: a few built in (own values), plus presets read from Winamp .eqf / .q1
// files the user copies to the iPod. Plain C, host-tested in tests/eq_presets_test.c.
#ifndef WINPOD_EQ_PRESETS_H
#define WINPOD_EQ_PRESETS_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    char name[64];
    float preamp_db;
    float band_db[10];   // 60 Hz .. 16 kHz, -12..12
} eq_preset;

extern const eq_preset eq_builtin_presets[];
extern const int eq_builtin_count;

// Parse a Winamp EQ file (.eqf holds one preset, .q1 a library; the format is the same).
// Returns the number of presets written to out (at most max), or -1 if it is not one.
int eq_presets_parse(const uint8_t *data, size_t len, eq_preset *out, int max);

// One stored slider byte to dB. In the file 0 is the top of the slider (+12 dB) and
// 63 the bottom (-12 dB): Winamp's Eq.cpp subtracts from the byte to raise a band.
float eq_preset_byte_to_db(uint8_t b);

#endif
