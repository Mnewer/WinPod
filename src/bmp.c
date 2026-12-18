#include "bmp.h"
#include <stdlib.h>
#include <string.h>

#define BI_RGB 0
#define BI_RLE8 1
#define BI_RLE4 2
#define BI_BITFIELDS 3

static uint32_t rd32(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
static uint16_t rd16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }

static void put(bmp_image *im, int x, int row, const uint8_t *bgr) {
    if (x < 0 || x >= im->w || row < 0 || row >= im->h) return;
    uint8_t *d = im->rgba + ((size_t)row * im->w + x) * 4;
    d[0] = bgr[2]; d[1] = bgr[1]; d[2] = bgr[0]; d[3] = 255;
}

// Palette index -> pixel. Rows are counted as stored (bottom-up unless top_down).
static void put_idx(bmp_image *im, int x, int y, int top_down, const uint8_t *pal, int ncolors, int idx) {
    if (idx >= ncolors) return;
    put(im, x, top_down ? y : im->h - 1 - y, pal + idx * 4);
}

static int decode_rle(const uint8_t *p, const uint8_t *end, bmp_image *im, int top_down,
                      const uint8_t *pal, int ncolors, int four) {
    int x = 0, y = 0;
    while (p + 1 < end) {
        int n = p[0], v = p[1];
        p += 2;
        if (n > 0) {                       // encoded run
            for (int i = 0; i < n; i++, x++)
                put_idx(im, x, y, top_down, pal, ncolors, four ? ((i & 1) ? v & 15 : v >> 4) : v);
        } else if (v == 0) {               // end of line
            x = 0; y++;
        } else if (v == 1) {               // end of bitmap
            return 0;
        } else if (v == 2) {               // delta
            if (p + 2 > end) return -1;
            x += p[0]; y += p[1]; p += 2;
        } else {                           // absolute run of v pixels, padded to 16 bits
            int bytes = four ? (v + 1) / 2 : v;
            if (p + bytes > end) return -1;
            for (int i = 0; i < v; i++, x++)
                put_idx(im, x, y, top_down, pal, ncolors, four ? ((i & 1) ? p[i / 2] & 15 : p[i / 2] >> 4) : p[i]);
            p += (bytes + 1) & ~1;
        }
    }
    return 0;
}

int bmp_decode(const uint8_t *data, size_t len, bmp_image *out) {
    memset(out, 0, sizeof *out);
    if (len < 54 || data[0] != 'B' || data[1] != 'M') return -1;
    uint32_t off = rd32(data + 10), hsize = rd32(data + 14);
    if (hsize < 40 || 14 + hsize > len) return -1;
    int32_t w = (int32_t)rd32(data + 18), h = (int32_t)rd32(data + 22);
    int bpp = rd16(data + 28);
    uint32_t comp = rd32(data + 30), used = rd32(data + 46);
    int top_down = h < 0;
    if (top_down) h = -h;
    if (w <= 0 || h <= 0 || w > 4096 || h > 4096 || off >= len) return -1;

    const uint8_t *pal = data + 14 + hsize;
    int ncolors = 0;
    if (bpp <= 8) {
        ncolors = used ? (int)used : 1 << bpp;
        if (ncolors > 256 || pal + ncolors * 4 > data + len) return -1;
    }

    out->w = w; out->h = h;
    out->rgba = calloc((size_t)w * h, 4);
    if (!out->rgba) return -1;
    for (size_t i = 3; i < (size_t)w * h * 4; i += 4) out->rgba[i] = 255;

    const uint8_t *px = data + off, *end = data + len;
    int ok = 0;
    // RLE rows may stop short of the width (base skin text.bmp, BALANCE.BMP). Those pixels
    // take palette colour 0, which is what Windows and macOS ImageIO show.
    if ((comp == BI_RLE8 || comp == BI_RLE4) && ncolors > 0)
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++) put(out, x, y, pal);
    if (comp == BI_RLE8 && bpp == 8) {
        ok = decode_rle(px, end, out, top_down, pal, ncolors, 0);
    } else if (comp == BI_RLE4 && bpp == 4) {
        ok = decode_rle(px, end, out, top_down, pal, ncolors, 1);
    } else if (comp == BI_RGB || (comp == BI_BITFIELDS && bpp == 32)) {
        size_t stride = (((size_t)w * bpp + 31) / 32) * 4;
        if (px + stride * h > end) ok = -1;
        for (int y = 0; ok == 0 && y < h; y++) {
            const uint8_t *r = px + stride * y;
            for (int x = 0; x < w; x++) {
                if (bpp == 24 || bpp == 32) {
                    // BITFIELDS in skins is the usual BGRX layout; the masks are not read.
                    put(out, x, top_down ? y : h - 1 - y, r + x * (bpp / 8));
                } else if (bpp == 8 || bpp == 4 || bpp == 1) {
                    int bit = x * bpp;
                    int idx = (r[bit / 8] >> (8 - bpp - bit % 8)) & ((1 << bpp) - 1);
                    put_idx(out, x, y, top_down, pal, ncolors, idx);
                } else {
                    ok = -1; break;
                }
            }
        }
    } else {
        ok = -1;
    }
    if (ok != 0) { free(out->rgba); memset(out, 0, sizeof *out); return -1; }
    return 0;
}
