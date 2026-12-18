// Windows BMP decoder for Winamp skin bitmaps. Plain C: it builds for the iPod and the Mac.
#ifndef WINPOD_BMP_H
#define WINPOD_BMP_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    int w, h;
    uint8_t *rgba;   // w*h*4 bytes, top row first, bytes R G B A, A always 255. free() it.
} bmp_image;

// Supports 1/4/8/24/32 bits, uncompressed, RLE8, RLE4 and 32-bit BITFIELDS.
// Returns 0 on success, -1 on a file it cannot read.
int bmp_decode(const uint8_t *data, size_t len, bmp_image *out);

#endif
