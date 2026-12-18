// Host tool: draw the main and EQ windows with src/skin.c into one PNG, at 3x with
// nearest-neighbour scaling, so sprite positions can be checked on the Mac.
//   make preview SKIN=private/skins/base
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <stdio.h>
#include <string.h>
#include "../src/skin.h"

static CGImageRef render(const skin_t *skin, int eq, const void *state) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, SKIN_W, SKIN_H, 8, SKIN_W * 4, cs, kCGImageAlphaNoneSkipLast);
    uint8_t *px = CGBitmapContextGetData(c);
    if (eq) skin_draw_eq(px, skin, state); else skin_draw_main(px, skin, state);
    CGImageRef img = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    CGColorSpaceRelease(cs);
    return img;
}

int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: skin_preview SKIN_DIR out.png\n"); return 2; }
    skin_t skin;
    int n = skin_load_dir(&skin, argv[1]);
    printf("%s: %d of %d sheets\n", argv[1], n, SKS_COUNT);
    if (n == 0) return 1;

    // Two rows: a playing state and a stopped state with buttons pressed.
    skin_main_state a = { SK_PLAYING, 125, "1. DJ Mike Llama - Llama Whippin' Intro (0:05)", 0, 56, 22, 2,
                          0.35f, 0.75f, -0.4f, 1, 0, 1, 0, SK_NONE };
    skin_main_state b = { SK_STOPPED, 0, "WinPod", 0, 0, 0, 0, 0, 0.2f, 0.6f, 0, 1, 0, 1, SK_PLAY };
    skin_eq_state ea = { 1, 0, 0, { 12, 8, 4, 0, -4, -8, -12, -6, 0, 6 }, SK_NONE };
    skin_eq_state eb = { 0, 1, -6, { 0 }, SK_EQ_BAND0 + 3 };
    ea.pressed = SK_EQ_PREAMP;
    for (int i = 0; i < VIS_BARS; i++) {   // a rock-like spectrum: strong lows, falling highs
        a.vis[i] = (uint8_t)(i < 4 ? 14 - i : 12 - i / 2);
        a.vis_peak[i] = (uint8_t)(a.vis[i] + 2 > VIS_HEIGHT ? VIS_HEIGHT : a.vis[i] + 2);
    }

    CGImageRef tiles[4] = { render(&skin, 0, &a), render(&skin, 1, &ea), render(&skin, 0, &b), render(&skin, 1, &eb) };
    const int k = 3, gap = 4;
    int W = (SKIN_W * 2 + gap) * k, H = (SKIN_H * 2 + gap) * k;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, W, H, 8, W * 4, cs, kCGImageAlphaNoneSkipLast);
    CGContextSetInterpolationQuality(c, kCGInterpolationNone);
    CGContextSetRGBFillColor(c, 1, 0, 1, 1);   // magenta gap shows anything not drawn
    CGContextFillRect(c, CGRectMake(0, 0, W, H));
    for (int i = 0; i < 4; i++) {
        int col = i % 2, row = i / 2;
        CGContextDrawImage(c, CGRectMake(col * (SKIN_W + gap) * k, H - (row + 1) * SKIN_H * k - row * gap * k,
                                         SKIN_W * k, SKIN_H * k), tiles[i]);
    }
    CGImageRef out = CGBitmapContextCreateImage(c);
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)argv[2], strlen(argv[2]), false);
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL(url, CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(dst, out, NULL);
    if (!CGImageDestinationFinalize(dst)) { fprintf(stderr, "write failed\n"); return 1; }
    printf("wrote %s\n", argv[2]);
    return 0;
}
