#include "eq_presets.h"
#include <string.h>

// Own values, chosen by ear for this player; not Winamp's built-in table.
const eq_preset eq_builtin_presets[] = {
    {"Flat",          0, { 0,  0,  0,  0,  0,  0, 0, 0, 0, 0}},
    {"Rock",         -3, { 5,  4,  2, -1, -2, -1, 2, 4, 5, 5}},
    {"Metal",        -4, { 6,  5,  1, -3, -4, -2, 2, 5, 6, 6}},
    {"Classic rock", -2, { 4,  3,  1,  0, -1,  0, 2, 3, 3, 3}},
    {"Loudness",     -4, { 6,  4,  1,  0, -1,  0, 1, 4, 6, 7}},
    {"Bass boost",   -5, { 8,  7,  5,  2,  0,  0, 0, 0, 0, 0}},
    {"Treble boost", -5, { 0,  0,  0,  0,  0,  2, 4, 7, 8, 8}},
    {"Vocal",        -3, {-3, -2,  0,  3,  5,  5, 3, 1, 0, -1}},
    {"Earbuds",      -2, { 4,  3,  1,  0,  0,  0, 1, 2, 3, 3}},
};
const int eq_builtin_count = sizeof eq_builtin_presets / sizeof eq_builtin_presets[0];

float eq_preset_byte_to_db(uint8_t b) {
    if (b > 63) b = 63;
    return (63 - b) / 63.0f * 24 - 12;
}

// Layout: 31-byte signature, then per preset a 257-byte NUL-padded name, 10 band bytes
// and 1 preamp byte. Source: Winamp's Eq.cpp ("Winamp EQ library file v1.1\x1A!--").
#define SIG "Winamp EQ library file v1.1\x1A!--"
#define SIG_LEN 31
#define NAME_LEN 257
#define ENTRY_LEN (NAME_LEN + 11)

int eq_presets_parse(const uint8_t *data, size_t len, eq_preset *out, int max) {
    if (len < SIG_LEN || memcmp(data, SIG, SIG_LEN) != 0) return -1;
    int n = 0;
    for (size_t off = SIG_LEN; off + ENTRY_LEN <= len && n < max; off += ENTRY_LEN, n++) {
        const uint8_t *e = data + off;
        eq_preset *p = &out[n];
        size_t name_len = 0;   // strnlen is missing from the iOS 4 libSystem
        while (name_len < NAME_LEN && e[name_len]) name_len++;
        if (name_len >= sizeof p->name) name_len = sizeof p->name - 1;
        memcpy(p->name, e, name_len);
        p->name[name_len] = 0;
        for (int i = 0; i < 10; i++) p->band_db[i] = eq_preset_byte_to_db(e[NAME_LEN + i]);
        p->preamp_db = eq_preset_byte_to_db(e[NAME_LEN + 10]);
    }
    return n;
}
