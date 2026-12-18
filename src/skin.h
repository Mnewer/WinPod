// Classic Winamp skin: load the bitmaps of a skin folder, draw the main and equalizer
// windows into an RGBA pixel buffer, and hit-test touches. Plain C, so the same code runs
// on the iPod and in the Mac preview tool (tools/skin_preview.c).
//
// Coordinates are skin pixels with the origin at the top left, as in the BMP files.
// Both windows are 275 x 116. Sprite positions follow the classic skin format
// (Winamp 2.x); the tables in skin.c hold them.
#ifndef WINPOD_SKIN_H
#define WINPOD_SKIN_H

#include "bmp.h"
#include "vis.h"

#define SKIN_W 275
#define SKIN_H 116

enum {
    SKS_MAIN, SKS_CBUTTONS, SKS_TITLEBAR, SKS_NUMBERS, SKS_TEXT, SKS_PLAYPAUS,
    SKS_MONOSTER, SKS_POSBAR, SKS_VOLUME, SKS_BALANCE, SKS_SHUFREP, SKS_EQMAIN,
    SKS_COUNT
};

typedef struct {
    bmp_image sheet[SKS_COUNT];   // rgba NULL when the skin lacks the file
    int balance_shared;           // sheet[SKS_BALANCE] is a copy of the volume sheet
    // viscolor.txt: 0 background, 1 dots, 2..17 spectrum rows top to bottom, 23 peaks.
    // Classic default colours when the skin has no file.
    uint8_t viscolor[24][3];
} skin_t;

// Element ids for hit-testing and the pressed state.
enum {
    SK_NONE = 0,
    SK_PREV, SK_PLAY, SK_PAUSE, SK_STOP, SK_NEXT, SK_EJECT,
    SK_POS, SK_VOL, SK_BAL, SK_SHUFFLE, SK_REPEAT, SK_EQBTN, SK_PLBTN,
    SK_EQ_ON, SK_EQ_AUTO, SK_EQ_PRESETS, SK_EQ_PREAMP,
    SK_EQ_BAND0  // SK_EQ_BAND0 + 0..9
};

enum { SK_STOPPED = 0, SK_PLAYING = 1, SK_PAUSED = 2 };

typedef struct {
    int play_state;          // SK_STOPPED / SK_PLAYING / SK_PAUSED
    int seconds;             // elapsed time shown in the big digits
    const char *title;       // marquee text, ASCII; NULL for none
    int marquee_px;          // scroll offset of the marquee in skin pixels
    int kbps, khz;           // 0 hides the number
    int channels;            // 1 mono, 2 stereo, 0 unknown
    float position;          // 0..1 song position
    float volume;            // 0..1
    float balance;           // -1 (left) .. 1 (right)
    int shuffle, repeat, eq_on, pl_on;
    int pressed;             // element under a finger, SK_NONE for none
    uint8_t vis[VIS_BARS];       // spectrum bar heights 0..VIS_HEIGHT
    uint8_t vis_peak[VIS_BARS];  // peak dots, 0 for none
} skin_main_state;

typedef struct {
    int on, autoload;
    float preamp_db;         // -12..12
    float band_db[10];       // -12..12
    int pressed;
} skin_eq_state;

// Loads every known bitmap from dir; file names match without regard to case.
// Returns the number of sheets found (0 = not a skin folder).
int skin_load_dir(skin_t *skin, const char *dir);
void skin_free(skin_t *skin);

// Draw a whole window into px: SKIN_W * SKIN_H pixels, 4 bytes R G B X, top row first.
void skin_draw_main(uint8_t *px, const skin_t *skin, const skin_main_state *st);
void skin_draw_eq(uint8_t *px, const skin_t *skin, const skin_eq_state *st);

// Element at a skin point, SK_NONE if none.
int skin_main_hit(float x, float y);
int skin_eq_hit(float x, float y);

// Slider value for a point while dragging element el:
// SK_POS, SK_VOL -> 0..1, SK_BAL -> -1..1, SK_EQ_PREAMP and bands -> -12..12 dB.
float skin_slider_value(int el, float x, float y);

#endif
