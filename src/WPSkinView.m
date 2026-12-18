#import "WPSkinView.h"
#import <QuartzCore/QuartzCore.h>
#include <mach/mach_time.h>

static uint64_t drawTicks, lastTake;
static NSString *snapshotDir;   // debug: write each window as PNG here, see +setSnapshotDir:

static void freeFrame(void *info, const void *data, size_t size) { free((void *)data); }

@implementation WPSkinView {
    const skin_t *skin;
    int tracking;   // element under the finger since touch down
    uint8_t *px;                // SKIN_W x SKIN_H RGBX; skin.c draws into it
    uint64_t lastSnapshot;
    BOOL drawn;                 // fb holds a frame for the states below
    skin_main_state lastMain;   // state of the frame in fb
    skin_eq_state lastEq;
    char lastTitle[256];
}
@synthesize delegate, isEQ;

- (id)initWithSkin:(const skin_t *)s eq:(BOOL)e scale:(CGFloat)scale {
    // The bounds stay at skin size; only the transform scales, so the layer holds a
    // 275 x 116 image and Core Animation magnifies it.
    if ((self = [super initWithFrame:CGRectMake(0, 0, SKIN_W, SKIN_H)])) {
        skin = s;
        isEQ = e;
        self.opaque = YES;
        self.layer.magnificationFilter = kCAFilterNearest;
        self.transform = CGAffineTransformMakeScale(scale, scale);
        px = calloc(SKIN_W * SKIN_H, 4);
    }
    return self;
}

- (void)dealloc {
    free(px);
    [super dealloc];
}

+ (void)setSnapshotDir:(NSString *)dir {
    [snapshotDir release];
    snapshotDir = [dir copy];
}

+ (double)takeDrawLoad {
    uint64_t now = mach_absolute_time();
    double load = lastTake && now > lastTake ? (double)drawTicks / (now - lastTake) : 0;
    drawTicks = 0;
    lastTake = now;
    return load;
}

- (void)update {
    // Draw only when something on screen changes: most ticks change nothing.
    const char *title = main.title ? main.title : "";
    if (drawn && (isEQ ? memcmp(&eq, &lastEq, sizeof eq) == 0
                       : (memcmp(&main, &lastMain, sizeof main) == 0 && strcmp(title, lastTitle) == 0)))
        return;
    uint64_t t0 = mach_absolute_time();
    if (isEQ) skin_draw_eq(px, skin, &eq);
    else skin_draw_main(px, skin, &main);
    // Each frame gets its own copy of the pixels: the layer may still be reading the
    // previous image when the next frame is drawn, so the buffers must not be shared.
    size_t bytes = SKIN_W * SKIN_H * 4;
    void *copy = malloc(bytes);
    memcpy(copy, px, bytes);
    CGDataProviderRef dp = CGDataProviderCreateWithData(NULL, copy, bytes, freeFrame);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGImageRef img = CGImageCreate(SKIN_W, SKIN_H, 8, 32, SKIN_W * 4, cs, (CGBitmapInfo)kCGImageAlphaNoneSkipLast,
                                   dp, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(cs);
    CGDataProviderRelease(dp);
    self.layer.contents = (id)img;
    drawTicks += mach_absolute_time() - t0;
    static mach_timebase_info_data_t tb;
    if (tb.denom == 0) mach_timebase_info(&tb);
    if (snapshotDir && (t0 - lastSnapshot) * tb.numer / tb.denom > 2000000000ULL) {   // every 2 s
        lastSnapshot = t0;
        NSData *png = UIImagePNGRepresentation([UIImage imageWithCGImage:img]);
        [png writeToFile:[snapshotDir stringByAppendingPathComponent:isEQ ? @"eq.png" : @"main.png"] atomically:YES];
    }
    CGImageRelease(img);
    drawn = YES;
    lastEq = eq;
    lastMain = main;
    strlcpy(lastTitle, title, sizeof lastTitle);
}

- (int)hitAt:(CGPoint)p {
    return isEQ ? skin_eq_hit(p.x, p.y) : skin_main_hit(p.x, p.y);
}

static BOOL isSlider(int el) {
    return el == SK_POS || el == SK_VOL || el == SK_BAL || el == SK_EQ_PREAMP ||
           (el >= SK_EQ_BAND0 && el < SK_EQ_BAND0 + 10);
}

- (void)setPressed:(int)el {
    if (isEQ) eq.pressed = el; else main.pressed = el;
    [self update];
}

- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
    // locationInView: gives bounds coordinates, which are skin pixels.
    CGPoint p = [[touches anyObject] locationInView:self];
    tracking = [self hitAt:p];
    if (tracking == SK_NONE) return;
    [self setPressed:tracking];
    if (isSlider(tracking))
        [delegate skinView:self slider:tracking value:skin_slider_value(tracking, p.x, p.y) done:NO];
}

- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event {
    if (tracking == SK_NONE) return;
    CGPoint p = [[touches anyObject] locationInView:self];
    if (isSlider(tracking)) {
        [delegate skinView:self slider:tracking value:skin_slider_value(tracking, p.x, p.y) done:NO];
    } else {
        // A button shows pressed only while the finger is on it, as on the desktop.
        [self setPressed:[self hitAt:p] == tracking ? tracking : SK_NONE];
    }
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
    if (tracking == SK_NONE) return;
    CGPoint p = [[touches anyObject] locationInView:self];
    int el = tracking;
    tracking = SK_NONE;
    [self setPressed:SK_NONE];
    if (isSlider(el)) [delegate skinView:self slider:el value:skin_slider_value(el, p.x, p.y) done:YES];
    else if ([self hitAt:p] == el) [delegate skinView:self tapped:el];
}

- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event {
    tracking = SK_NONE;
    [self setPressed:SK_NONE];
}

@end
