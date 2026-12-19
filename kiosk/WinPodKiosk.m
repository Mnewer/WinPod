// WinPodKiosk: loaded into SpringBoard by MobileSubstrate (see WinPodKiosk.plist).
// Opens WinPod when SpringBoard starts and again when WinPod exits. While WinPod is in
// front, the Home button controls WinPod: click = play/pause, double click = next track,
// hold = leave kiosk mode and show the home screen.
// Hooks use the plain Objective-C runtime, so the dylib does not link CydiaSubstrate;
// Substrate only loads it. Method names and types were read from the 4.2.1
// SpringBoard binary (docs/build-log.md, step 9).
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <notify.h>
#include <unistd.h>

#define WINPOD_ID @"com.jocodes.winpod"
// Kill switch: when this file exists the tweak does nothing. Read on every call, so
// creating it over SSH takes effect without a respring.
#define KILL_FILE "/var/mobile/Media/WinPod/kiosk-off"
// Delay before opening WinPod: SpringBoard is still setting up when its
// applicationDidFinishLaunching: returns.
#define LAUNCH_DELAY 2.0
// After unlocking, wait for the lock screen to go away: WinPod opened during that
// animation was killed with signal 9 (build log, step 10).
#define UNLOCK_DELAY 1.5
// A second click within this time is a double click. A single click waits this long.
#define DOUBLE_CLICK 0.3
#define HOLD_TIME 5.0
// Darwin notifications WinPod listens for. Keep in step with src/WPViewController.m.
#define NOTE_PLAYPAUSE "com.jocodes.winpod.home.playpause"
#define NOTE_NEXT "com.jocodes.winpod.home.next"

// SpringBoard's private classes, declared only for the selectors we send.
@interface NSObject (WinPodKioskSpringBoard)
+ (id)sharedInstance;
+ (id)sharedAwayController;
- (id)applicationWithDisplayIdentifier:(NSString *)ident;
- (void)activateApplicationAnimated:(id)app;
- (NSString *)displayIdentifier;
- (BOOL)isLocked;
- (BOOL)isDimmed;
- (void)unlockWithSound:(BOOL)sound;
- (id)_accessibilityFrontMostApplication;
- (BOOL)clickedMenuButton;
@end

static BOOL kioskOff(void) {
    return access(KILL_FILE, F_OK) == 0;
}

// Set by a Home hold: WinPod is not reopened until it is opened by hand (from its icon)
// or SpringBoard restarts.
static BOOL leftKiosk;

static BOOL isWinPod(id app) {
    return app && [[app displayIdentifier] isEqualToString:WINPOD_ID];
}

static BOOL downIsOurs;      // the press that is down now was taken from SpringBoard
static BOOL holdFired;
static BOOL clickPending;    // a first click is waiting for a possible second

@interface WPKiosk : NSObject
+ (void)openWinPod;
+ (void)openWinPodLater;
+ (void)singleClick;
+ (void)held;
@end

@implementation WPKiosk
+ (void)openWinPodLater {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(openWinPod) object:nil];
    [self performSelector:@selector(openWinPod) withObject:nil afterDelay:LAUNCH_DELAY];
}

+ (void)openWinPod {
    if (kioskOff()) { NSLog(@"WinPodKiosk: kiosk-off present, not opening WinPod"); return; }
    if (leftKiosk) return;
    id app = [[objc_getClass("SBApplicationController") sharedInstance]
                applicationWithDisplayIdentifier:WINPOD_ID];
    if (!app) { NSLog(@"WinPodKiosk: %@ not installed", WINPOD_ID); return; }
    id away = [objc_getClass("SBAwayController") sharedAwayController];
    if (away && [away isLocked]) {
        // Without a passcode this dismisses the lock screen; with one, iOS asks for it.
        [away unlockWithSound:NO];
        NSLog(@"WinPodKiosk: unlocked, opening WinPod in %.1f s", UNLOCK_DELAY);
        [self performSelector:@selector(openWinPod) withObject:nil afterDelay:UNLOCK_DELAY];
        return;
    }
    [[objc_getClass("SBUIController") sharedInstance] activateApplicationAnimated:app];
    NSLog(@"WinPodKiosk: opened WinPod");
}

+ (void)singleClick {
    clickPending = NO;
    notify_post(NOTE_PLAYPAUSE);
}

+ (void)held {
    NSLog(@"WinPodKiosk: Home held, leaving kiosk mode");
    holdFired = YES;
    clickPending = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(singleClick) object:nil];
    leftKiosk = YES;
    [[objc_getClass("SBUIController") sharedInstance] clickedMenuButton];
}
@end

static IMP origDidFinishLaunching, origExitedCommon, origLaunchSucceeded;
static IMP origMenuDown, origMenuUp;

static void hookDidFinishLaunching(id self, SEL _cmd, id app) {
    ((void (*)(id, SEL, id))origDidFinishLaunching)(self, _cmd, app);
    [WPKiosk openWinPodLater];
}

static void hookExitedCommon(id self, SEL _cmd) {
    ((void (*)(id, SEL))origExitedCommon)(self, _cmd);
    if (isWinPod(self) && !leftKiosk) {
        NSLog(@"WinPodKiosk: WinPod exited");
        [WPKiosk openWinPodLater];
    }
}

// WinPod opened by hand after a Home hold: back in kiosk mode.
static void hookLaunchSucceeded(id self, SEL _cmd, BOOL flag) {
    ((void (*)(id, SEL, BOOL))origLaunchSucceeded)(self, _cmd, flag);
    if (isWinPod(self) && leftKiosk) {
        leftKiosk = NO;
        NSLog(@"WinPodKiosk: WinPod opened again, kiosk mode back on");
    }
}

// The Home button belongs to WinPod only when WinPod is in front of an unlocked,
// lit screen. Otherwise SpringBoard gets it, so Home still wakes the iPod.
static BOOL homeIsOurs(id springboard) {
    if (kioskOff() || leftKiosk) return NO;
    id away = [objc_getClass("SBAwayController") sharedAwayController];
    if (away && ([away isLocked] || [away isDimmed])) return NO;
    return isWinPod([springboard _accessibilityFrontMostApplication]);
}

static void hookMenuDown(id self, SEL _cmd, void *event) {
    downIsOurs = homeIsOurs(self);
    if (!downIsOurs) { ((void (*)(id, SEL, void *))origMenuDown)(self, _cmd, event); return; }
    holdFired = NO;
    [WPKiosk performSelector:@selector(held) withObject:nil afterDelay:HOLD_TIME];
}

static void hookMenuUp(id self, SEL _cmd, void *event) {
    if (!downIsOurs) { ((void (*)(id, SEL, void *))origMenuUp)(self, _cmd, event); return; }
    downIsOurs = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:[WPKiosk class] selector:@selector(held) object:nil];
    if (holdFired) return;
    if (clickPending) {
        clickPending = NO;
        [NSObject cancelPreviousPerformRequestsWithTarget:[WPKiosk class]
                                                 selector:@selector(singleClick) object:nil];
        notify_post(NOTE_NEXT);
    } else {
        clickPending = YES;
        [WPKiosk performSelector:@selector(singleClick) withObject:nil afterDelay:DOUBLE_CLICK];
    }
}

// Replaces cls's own -sel and returns the old IMP, or NULL when the method is missing,
// so a SpringBoard without it keeps running unhooked.
static IMP swap(const char *cls, SEL sel, IMP imp) {
    Class c = objc_getClass(cls);
    Method m = c ? class_getInstanceMethod(c, sel) : NULL;
    if (!m) { NSLog(@"WinPodKiosk: no -[%s %s], not hooked", cls, sel_getName(sel)); return NULL; }
    return method_setImplementation(m, imp);
}

__attribute__((constructor)) static void init(void) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    origDidFinishLaunching = swap("SpringBoard", @selector(applicationDidFinishLaunching:),
                                  (IMP)hookDidFinishLaunching);
    origExitedCommon = swap("SBApplication", @selector(exitedCommon), (IMP)hookExitedCommon);
    origLaunchSucceeded = swap("SBApplication", @selector(launchSucceeded:), (IMP)hookLaunchSucceeded);
    // Both or neither: a hooked down without its up would leave the button stuck.
    Method down = class_getInstanceMethod(objc_getClass("SpringBoard"), @selector(menuButtonDown:));
    Method up = class_getInstanceMethod(objc_getClass("SpringBoard"), @selector(menuButtonUp:));
    if (down && up) {
        origMenuDown = method_setImplementation(down, (IMP)hookMenuDown);
        origMenuUp = method_setImplementation(up, (IMP)hookMenuUp);
    } else {
        NSLog(@"WinPodKiosk: menu button methods missing, Home not hooked");
    }
    NSLog(@"WinPodKiosk: loaded, kiosk %s", kioskOff() ? "off" : "on");
    [pool release];
}
