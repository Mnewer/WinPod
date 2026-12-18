#include "skin.h"
#include "bmp.h"
#include <ctype.h>
#include <dirent.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

static int clamp255(int v) { return v < 0 ? 0 : v > 255 ? 255 : v; }

static const char *const sheet_file[SKS_COUNT] = {
    "main.bmp", "cbuttons.bmp", "titlebar.bmp", "numbers.bmp", "text.bmp", "playpaus.bmp",
    "monoster.bmp", "posbar.bmp", "volume.bmp", "balance.bmp", "shufrep.bmp", "eqmain.bmp",
};

// ---------------------------------------------------------------- loading

// Red at the top of the box to green at the bottom, grey peaks: the classic look.
static const uint8_t default_viscolor[24][3] = {
    {0, 0, 0},       {24, 33, 41},    {239, 49, 16},   {206, 41, 16},   {214, 90, 0},
    {214, 102, 0},   {214, 115, 0},   {198, 123, 8},   {222, 165, 24},  {214, 181, 33},
    {189, 222, 41},  {148, 222, 33},  {41, 206, 16},   {50, 190, 16},   {57, 181, 16},
    {49, 156, 8},    {41, 148, 0},    {24, 132, 8},    {255, 255, 255}, {214, 214, 222},
    {181, 189, 189}, {160, 170, 175}, {148, 156, 165}, {150, 150, 150},
};

// viscolor.txt: one colour a line as "r,g,b", anything after the third number ignored.
static void load_viscolor(const char *path, uint8_t out[24][3]) {
    FILE *f = fopen(path, "r");
    if (!f) return;
    char line[256];
    for (int n = 0; n < 24 && fgets(line, sizeof line, f); ) {
        int r, g, b;
        if (sscanf(line, " %d , %d , %d", &r, &g, &b) == 3) {
            out[n][0] = (uint8_t)clamp255(r); out[n][1] = (uint8_t)clamp255(g); out[n][2] = (uint8_t)clamp255(b);
            n++;
        }
    }
    fclose(f);
}

static int load_bmp(const char *path, bmp_image *im) {
    FILE *f = fopen(path, "rb");
    if (!f) return -1;
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *buf = (n > 0 && n < 8 << 20) ? malloc(n) : NULL;
    size_t got = buf ? fread(buf, 1, n, f) : 0;
    fclose(f);
    int bad = !buf || got != (size_t)n || bmp_decode(buf, n, im) != 0;
    free(buf);
    return bad ? -1 : 0;
}

int skin_load_dir(skin_t *skin, const char *dir) {
    memset(skin, 0, sizeof *skin);
    memcpy(skin->viscolor, default_viscolor, sizeof default_viscolor);
    DIR *d = opendir(dir);
    if (!d) return 0;
    int found = 0;
    struct dirent *e;
    while ((e = readdir(d)) != NULL) {
        if (strcasecmp(e->d_name, "viscolor.txt") == 0) {
            char path[1024];
            snprintf(path, sizeof path, "%s/%s", dir, e->d_name);
            load_viscolor(path, skin->viscolor);
        }
        for (int i = 0; i < SKS_COUNT; i++) {
            if (skin->sheet[i].rgba || strcasecmp(e->d_name, sheet_file[i]) != 0) continue;
            char path[1024];
            snprintf(path, sizeof path, "%s/%s", dir, e->d_name);
            if (load_bmp(path, &skin->sheet[i]) == 0) found++;
        }
    }
    closedir(d);
    // Winamp draws the balance slider from volume.bmp when a skin has no balance.bmp.
    if (!skin->sheet[SKS_BALANCE].rgba && skin->sheet[SKS_VOLUME].rgba) {
        skin->sheet[SKS_BALANCE] = skin->sheet[SKS_VOLUME];
        skin->balance_shared = 1;
    }
    return found;
}

void skin_free(skin_t *skin) {
    for (int i = 0; i < SKS_COUNT; i++)
        if (!(i == SKS_BALANCE && skin->balance_shared)) free(skin->sheet[i].rgba);
    memset(skin, 0, sizeof *skin);
}

// ---------------------------------------------------------------- drawing

// The window is drawn in software into a SKIN_W x SKIN_H RGBA buffer: on the iPod's
// ARM11 one CoreGraphics draw per sprite cost 16 % CPU at 4 frames a second.
typedef struct {
    uint8_t *px;          // SKIN_W * SKIN_H * 4
    int cx0, cy0, cx1, cy1;  // clip rect, end exclusive
} canvas;

// Copy a w x h sprite from (sx, sy) of a sheet to (dx, dy) of the window, top-left
// coordinates, clipped to the canvas clip rect. A sprite outside its sheet is skipped.
static void blit(canvas *c, const skin_t *s, int sheet, int sx, int sy, int w, int h, int dx, int dy) {
    const bmp_image *im = &s->sheet[sheet];
    if (!im->rgba || w <= 0 || h <= 0 || sx < 0 || sy < 0 || sx + w > im->w || sy + h > im->h) return;
    int x0 = dx < c->cx0 ? c->cx0 : dx, x1 = dx + w > c->cx1 ? c->cx1 : dx + w;
    int y0 = dy < c->cy0 ? c->cy0 : dy, y1 = dy + h > c->cy1 ? c->cy1 : dy + h;
    if (x0 >= x1 || y0 >= y1) return;
    for (int y = y0; y < y1; y++)
        memcpy(c->px + ((size_t)y * SKIN_W + x0) * 4,
               im->rgba + ((size_t)(sy + y - dy) * im->w + sx + x0 - dx) * 4, (size_t)(x1 - x0) * 4);
}

static void fill(canvas *c, const uint8_t *rgb, int x, int y, int w, int h) {
    for (int yy = y; yy < y + h; yy++)
        for (int xx = x; xx < x + w; xx++) {
            if (xx < c->cx0 || xx >= c->cx1 || yy < c->cy0 || yy >= c->cy1) continue;
            uint8_t *p = c->px + ((size_t)yy * SKIN_W + xx) * 4;
            p[0] = rgb[0]; p[1] = rgb[1]; p[2] = rgb[2]; p[3] = 255;
        }
}

// Spectrum in the 76 x 16 box at (24, 43): each pixel row has its own colour, so a tall
// bar runs green to red. The box background comes from main.bmp.
static void draw_vis(canvas *c, const skin_t *s, const skin_main_state *st) {
    for (int i = 0; i < VIS_BARS; i++) {
        int x = 24 + i * 4, h = st->vis[i] > VIS_HEIGHT ? VIS_HEIGHT : st->vis[i];
        for (int row = VIS_HEIGHT - h; row < VIS_HEIGHT; row++)
            fill(c, s->viscolor[2 + row], x, 43 + row, 3, 1);
        int p = st->vis_peak[i];
        if (p > 0 && p <= VIS_HEIGHT) fill(c, s->viscolor[23], x, 43 + VIS_HEIGHT - p, 3, 1);
    }
}

static int clampi(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }
static float clampf(float v, float lo, float hi) { return v < lo ? lo : v > hi ? hi : v; }

// text.bmp: 5 x 6 glyphs, three rows. The text is Latin-1: the font has Å Ö Ä, so
// Norwegian Æ Ø fold to Ä Ö, and other accented letters fold to the plain letter.
static void glyph(int ch, int *col, int *row) {
    static const char row1[] = "0123456789\x85.:()-'!_+\\/[]^&%,=$#";
    static const char fold[] = "AAAAAAACEEEEIIIIDNOOOOOXOUUUUYPSAAAAAAACEEEEIIIIDNOOOOO/OUUUUYPY";
    *row = 2;
    if (ch == 0xC5 || ch == 0xE5) { *col = 0; return; }
    if (ch == 0xD6 || ch == 0xF6 || ch == 0xD8 || ch == 0xF8) { *col = 1; return; }
    if (ch == 0xC4 || ch == 0xE4 || ch == 0xC6 || ch == 0xE6) { *col = 2; return; }
    if (ch >= 0xC0) ch = fold[ch - 0xC0];
    if (ch < 0x80) ch = toupper(ch);
    *row = 0;
    if (ch >= 'A' && ch <= 'Z') { *col = ch - 'A'; return; }
    if (ch == '"') { *col = 26; return; }
    if (ch == '@') { *col = 27; return; }
    const char *p = ch ? strchr(row1, ch) : NULL;
    if (p) { *row = 1; *col = (int)(p - row1); return; }
    if (ch == '?') { *row = 2; *col = 3; return; }
    if (ch == '*') { *row = 2; *col = 4; return; }
    if (ch == '<') { *row = 1; *col = 13; return; }   // no glyph: use '(' and ')'
    if (ch == '>') { *row = 1; *col = 14; return; }
    *col = 30;                                       // space, and anything unknown
}

static void draw_text(canvas *c, const skin_t *s, const char *t, int x, int y) {
    for (; *t; t++, x += 5) {
        int col, row;
        glyph((unsigned char)*t, &col, &row);
        blit(c, s, SKS_TEXT, col * 5, row * 6, 5, 6, x, y);
    }
}

// Right-aligned number in text.bmp digits, n characters wide.
static void draw_small_number(canvas *c, const skin_t *s, int v, int n, int x, int y) {
    char buf[8];
    snprintf(buf, sizeof buf, "%*d", n, v);
    draw_text(c, s, buf + strlen(buf) - n, x, y);
}

static void draw_digit(canvas *c, const skin_t *s, int d, int x) {
    blit(c, s, SKS_NUMBERS, d * 9, 0, 9, 13, x, 26);
}

static canvas full(uint8_t *px) { canvas c = { px, 0, 0, SKIN_W, SKIN_H }; return c; }

void skin_draw_main(uint8_t *px, const skin_t *s, const skin_main_state *st) {
    canvas cv = full(px), *c = &cv;
    blit(c, s, SKS_MAIN, 0, 0, SKIN_W, SKIN_H, 0, 0);
    blit(c, s, SKS_TITLEBAR, 27, 0, SKIN_W, 14, 0, 0);
    if (st->play_state == SK_PLAYING) draw_vis(c, s, st);

    // Play state indicator and time.
    int ps = st->play_state;
    blit(c, s, SKS_PLAYPAUS, ps == SK_PLAYING ? 0 : ps == SK_PAUSED ? 9 : 18, 0, 9, 9, 26, 28);
    blit(c, s, SKS_PLAYPAUS, ps == SK_PLAYING ? 39 : 36, 0, 3, 9, 24, 28);
    if (ps != SK_STOPPED) {
        int m = clampi(st->seconds / 60, 0, 99), sec = clampi(st->seconds, 0, 99 * 60 + 59) % 60;
        draw_digit(c, s, m / 10, 48);
        draw_digit(c, s, m % 10, 60);
        draw_digit(c, s, sec / 10, 78);
        draw_digit(c, s, sec % 10, 90);
    }

    // Marquee: the title scrolls in a 154 x 6 box at (111, 27).
    if (st->title && *st->title) {
        int len = (int)strlen(st->title) * 5;
        c->cx0 = 111; c->cy0 = 27; c->cx1 = 111 + 154; c->cy1 = 27 + 6;
        if (len <= 154) {
            draw_text(c, s, st->title, 111, 27);
        } else {
            int off = st->marquee_px % len;
            draw_text(c, s, st->title, 111 - off, 27);
            draw_text(c, s, st->title, 111 - off + len, 27);
        }
        c->cx0 = 0; c->cy0 = 0; c->cx1 = SKIN_W; c->cy1 = SKIN_H;
    }
    if (st->kbps > 0) draw_small_number(c, s, st->kbps, 3, 111, 43);
    if (st->khz > 0) draw_small_number(c, s, st->khz, 2, 156, 43);
    blit(c, s, SKS_MONOSTER, 29, st->channels == 1 ? 0 : 12, 27, 12, 212, 41);
    blit(c, s, SKS_MONOSTER, 0, st->channels == 2 ? 0 : 12, 29, 12, 239, 41);

    // Volume: 28 backgrounds of 68 x 15, thumb 14 x 11 at y 422 (pressed at x 0).
    float vol = clampf(st->volume, 0, 1);
    blit(c, s, SKS_VOLUME, 0, (int)lroundf(vol * 27) * 15, 68, 13, 107, 57);
    blit(c, s, SKS_VOLUME, st->pressed == SK_VOL ? 0 : 15, 422, 14, 11, 107 + (int)lroundf(vol * 54), 58);

    // Balance: the backgrounds start at x 9 and are 38 wide; the colour follows |balance|.
    float bal = clampf(st->balance, -1, 1);
    blit(c, s, SKS_BALANCE, 9, (int)lroundf(fabsf(bal) * 27) * 15, 38, 13, 177, 57);
    blit(c, s, SKS_BALANCE, st->pressed == SK_BAL ? 0 : 15, 422, 14, 11,
         177 + (int)lroundf((bal + 1) / 2 * 24), 58);

    // EQ and playlist toggles, shuffle, repeat.
    blit(c, s, SKS_SHUFREP, st->pressed == SK_EQBTN ? 46 : 0, st->eq_on ? 73 : 61, 23, 12, 219, 58);
    blit(c, s, SKS_SHUFREP, st->pressed == SK_PLBTN ? 69 : 23, st->pl_on ? 73 : 61, 23, 12, 242, 58);
    blit(c, s, SKS_SHUFREP, 28, (st->shuffle ? 30 : 0) + (st->pressed == SK_SHUFFLE ? 15 : 0), 47, 15, 164, 89);
    blit(c, s, SKS_SHUFREP, 0, (st->repeat ? 30 : 0) + (st->pressed == SK_REPEAT ? 15 : 0), 28, 15, 210, 89);

    // Position bar; no thumb when stopped.
    blit(c, s, SKS_POSBAR, 0, 0, 248, 10, 16, 72);
    if (ps != SK_STOPPED)
        blit(c, s, SKS_POSBAR, st->pressed == SK_POS ? 278 : 248, 0, 29, 10,
             16 + (int)lroundf(clampf(st->position, 0, 1) * 219), 72);

    // Transport buttons: up row at y 0, pressed row at y 18 (eject 16).
    static const struct { int el, sx, w, h, dx, dy; } btn[] = {
        {SK_PREV, 0, 23, 18, 16, 88},  {SK_PLAY, 23, 23, 18, 39, 88}, {SK_PAUSE, 46, 23, 18, 62, 88},
        {SK_STOP, 69, 23, 18, 85, 88}, {SK_NEXT, 92, 22, 18, 108, 88}, {SK_EJECT, 114, 22, 16, 136, 89},
    };
    for (unsigned i = 0; i < sizeof btn / sizeof btn[0]; i++)
        blit(c, s, SKS_CBUTTONS, btn[i].sx, st->pressed == btn[i].el ? btn[i].h : 0, btn[i].w, btn[i].h,
             btn[i].dx, btn[i].dy);
}

// EQ slider: 14 x 63 at (x, 38). 28 background frames, 14 per row, 15 apart across and
// 65 apart down, from (13, 164); frame 0 is -12 dB. Thumb 11 x 11 at (0, 164), pressed (0, 176).
static void draw_eq_slider(canvas *c, const skin_t *s, int x, float db, int pressed) {
    float frac = (clampf(db, -12, 12) + 12) / 24;
    int f = (int)lroundf(frac * 27);
    blit(c, s, SKS_EQMAIN, 13 + (f % 14) * 15, 164 + (f / 14) * 65, 14, 63, x, 38);
    blit(c, s, SKS_EQMAIN, 0, pressed ? 176 : 164, 11, 11, x + 1, 38 + (int)lroundf((1 - frac) * 51));
}

static int graph_y(float db) { return clampi(9 - (int)lroundf(clampf(db, -12, 12) / 12 * 9), 0, 18); }

void skin_draw_eq(uint8_t *px, const skin_t *s, const skin_eq_state *st) {
    canvas cv = full(px), *c = &cv;
    blit(c, s, SKS_EQMAIN, 0, 0, SKIN_W, SKIN_H, 0, 0);
    blit(c, s, SKS_EQMAIN, 0, 134, SKIN_W, 14, 0, 0);
    int p = st->pressed;
    blit(c, s, SKS_EQMAIN, st->on ? (p == SK_EQ_ON ? 187 : 69) : (p == SK_EQ_ON ? 128 : 10), 119, 26, 12, 14, 18);
    blit(c, s, SKS_EQMAIN, st->autoload ? (p == SK_EQ_AUTO ? 213 : 95) : (p == SK_EQ_AUTO ? 154 : 36), 119,
         32, 12, 40, 18);
    blit(c, s, SKS_EQMAIN, 224, p == SK_EQ_PRESETS ? 176 : 164, 44, 12, 217, 18);

    // Response graph, 113 x 19 at (86, 17): preamp line, then the bands joined by straight
    // lines. Each pixel takes its colour from the 1 x 19 strip at (115, 294) by its row.
    blit(c, s, SKS_EQMAIN, 0, 294, 113, 19, 86, 17);
    blit(c, s, SKS_EQMAIN, 0, 314, 113, 1, 86, 17 + graph_y(st->preamp_db));
    int prev = -1;
    for (int x = 0; x < 113; x++) {
        float t = x * 9.0f / 112, fl = floorf(t);
        int i = (int)fl;
        float db = i >= 9 ? st->band_db[9] : st->band_db[i] + (st->band_db[i + 1] - st->band_db[i]) * (t - fl);
        int y = graph_y(db);
        int y0 = prev < 0 ? y : (prev < y ? prev + 1 : y), y1 = prev < 0 ? y : (prev > y ? prev - 1 : y);
        for (int yy = y0 < y1 ? y0 : y1; yy <= (y0 > y1 ? y0 : y1); yy++)
            blit(c, s, SKS_EQMAIN, 115, 294 + yy, 1, 1, 86 + x, 17 + yy);
        prev = y;
    }

    draw_eq_slider(c, s, 21, st->preamp_db, p == SK_EQ_PREAMP);
    for (int i = 0; i < 10; i++) draw_eq_slider(c, s, 78 + 18 * i, st->band_db[i], p == SK_EQ_BAND0 + i);
}

// ---------------------------------------------------------------- touch

typedef struct { int el, x, y, w, h; } hit_rect;

static int hit(const hit_rect *r, int n, float x, float y) {
    for (int i = 0; i < n; i++)
        if (x >= r[i].x && x < r[i].x + r[i].w && y >= r[i].y && y < r[i].y + r[i].h) return r[i].el;
    return SK_NONE;
}

int skin_main_hit(float x, float y) {
    // Areas are the sprite rects, grown a little where a finger needs it.
    static const hit_rect r[] = {
        {SK_PREV, 16, 86, 23, 22},  {SK_PLAY, 39, 86, 23, 22},  {SK_PAUSE, 62, 86, 23, 22},
        {SK_STOP, 85, 86, 23, 22},  {SK_NEXT, 108, 86, 22, 22}, {SK_EJECT, 136, 86, 22, 22},
        {SK_POS, 16, 68, 248, 18},  {SK_VOL, 107, 54, 68, 14},  {SK_BAL, 177, 54, 38, 14},
        {SK_EQBTN, 219, 54, 23, 16}, {SK_PLBTN, 242, 54, 23, 16},
        {SK_SHUFFLE, 164, 86, 46, 22}, {SK_REPEAT, 210, 86, 28, 22},
    };
    return hit(r, sizeof r / sizeof r[0], x, y);
}

int skin_eq_hit(float x, float y) {
    static const hit_rect r[] = {
        {SK_EQ_ON, 14, 14, 26, 20}, {SK_EQ_AUTO, 40, 14, 32, 20}, {SK_EQ_PRESETS, 217, 14, 44, 20},
    };
    int el = hit(r, sizeof r / sizeof r[0], x, y);
    if (el != SK_NONE || y < 36 || y > 104) return el;
    // Sliders: take the whole column, 18 px for a band, so a finger does not miss.
    if (x >= 14 && x < 42) return SK_EQ_PREAMP;
    if (x >= 74 && x < 74 + 18 * 10) return SK_EQ_BAND0 + (int)((x - 74) / 18);
    return SK_NONE;
}

float skin_slider_value(int el, float x, float y) {
    switch (el) {
    case SK_POS: return clampf((x - 16 - 14.5f) / 219, 0, 1);
    case SK_VOL: return clampf((x - 107 - 7) / 54, 0, 1);
    case SK_BAL: return clampf((x - 177 - 7) / 24 * 2 - 1, -1, 1);
    default:
        if (el == SK_EQ_PREAMP || (el >= SK_EQ_BAND0 && el < SK_EQ_BAND0 + 10)) {
            float frac = 1 - (y - 38 - 5.5f) / 51;   // thumb centre under the finger
            return clampf(frac, 0, 1) * 24 - 12;
        }
        return 0;
    }
}
