// Host tool: decode a BMP with src/bmp.c and write it as PNG, to check the decoder.
//   xcrun clang -O2 -Wall tools/bmp2png.c src/bmp.c -framework CoreGraphics -framework ImageIO \
//     -framework CoreFoundation -o build/bmp2png && build/bmp2png in.bmp out.png
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <stdio.h>
#include <stdlib.h>
#include "../src/bmp.h"

int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: bmp2png in.bmp out.png\n"); return 2; }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 1; }
    fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *buf = malloc(n);
    if (fread(buf, 1, n, f) != (size_t)n) { fprintf(stderr, "read failed\n"); return 1; }
    fclose(f);

    bmp_image im;
    if (bmp_decode(buf, n, &im) != 0) { fprintf(stderr, "%s: cannot decode\n", argv[1]); return 1; }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef dp = CGDataProviderCreateWithData(NULL, im.rgba, (size_t)im.w * im.h * 4, NULL);
    CGImageRef img = CGImageCreate(im.w, im.h, 8, 32, im.w * 4, cs, kCGImageAlphaNoneSkipLast, dp, NULL, false,
                                   kCGRenderingIntentDefault);
    // Oracle: macOS ImageIO decodes the same file; both are drawn into RGBA buffers and compared.
    CFURLRef inurl = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)argv[1], strlen(argv[1]), false);
    CGImageSourceRef src = CGImageSourceCreateWithURL(inurl, NULL);
    CGImageRef ref = src ? CGImageSourceCreateImageAtIndex(src, 0, NULL) : NULL;
    if (!ref || (int)CGImageGetWidth(ref) != im.w || (int)CGImageGetHeight(ref) != im.h) {
        fprintf(stderr, "%s: ImageIO size differs or cannot decode\n", argv[1]); return 1;
    }
    uint8_t *a = calloc((size_t)im.w * im.h, 4), *b = calloc((size_t)im.w * im.h, 4);
    CGContextRef ca = CGBitmapContextCreate(a, im.w, im.h, 8, im.w * 4, cs, kCGImageAlphaNoneSkipLast);
    CGContextRef cb = CGBitmapContextCreate(b, im.w, im.h, 8, im.w * 4, cs, kCGImageAlphaNoneSkipLast);
    CGContextDrawImage(ca, CGRectMake(0, 0, im.w, im.h), img);
    CGContextDrawImage(cb, CGRectMake(0, 0, im.w, im.h), ref);
    long diff = 0;
    for (size_t i = 0; i < (size_t)im.w * im.h * 4; i++) if (abs(a[i] - b[i]) > 1) diff++;
    if (diff) { fprintf(stderr, "%s: %ld bytes differ from ImageIO\n", argv[1], diff); return 1; }

    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)argv[2], strlen(argv[2]), false);
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL(url, CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(dst, img, NULL);
    if (!CGImageDestinationFinalize(dst)) { fprintf(stderr, "write failed\n"); return 1; }
    printf("%s: %dx%d, same pixels as ImageIO\n", argv[1], im.w, im.h);
    return 0;
}
