// WinPodKiosk: loaded into SpringBoard by MobileSubstrate (see WinPodKiosk.plist).
// Opens WinPod when SpringBoard starts and again when WinPod exits.
// Hooks use the plain Objective-C runtime, so the dylib does not link CydiaSubstrate;
// Substrate only loads it. Method names and types were read from the 4.2.1
// SpringBoard binary (docs/build-log.md, step 9).
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <unistd.h>

#define WINPOD_ID @"com.jocodes.winpod"
// Kill switch: when this file exists the tweak does nothing. Read on every call, so
// creating it over SSH takes effect without a respring.
#define KILL_FILE "/var/mobile/Media/WinPod/kiosk-off"
// Delay before opening WinPod: SpringBoard is still setting up when its
// applicationDidFinishLaunching: returns.
#define LAUNCH_DELAY 2.0

// SpringBoard's private classes, declared only for the selectors we send.
@interface NSObject (WinPodKioskSpringBoard)
+ (id)sharedInstance;
+ (id)sharedAwayController;
- (id)applicationWithDisplayIdentifier:(NSString *)ident;
- (void)activateApplicationAnimated:(id)app;
- (NSString *)displayIdentifier;
- (BOOL)isLocked;
- (void)unlockWithSound:(BOOL)sound;
@end

static BOOL kioskOff(void) {
    return access(KILL_FILE, F_OK) == 0;
}

@interface WPKiosk : NSObject
+ (void)openWinPod;
+ (void)openWinPodLater;
@end

@implementation WPKiosk
+ (void)openWinPodLater {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(openWinPod) object:nil];
    [self performSelector:@selector(openWinPod) withObject:nil afterDelay:LAUNCH_DELAY];
}

+ (void)openWinPod {
    if (kioskOff()) { NSLog(@"WinPodKiosk: kiosk-off present, not opening WinPod"); return; }
    id app = [[objc_getClass("SBApplicationController") sharedInstance]
                applicationWithDisplayIdentifier:WINPOD_ID];
    if (!app) { NSLog(@"WinPodKiosk: %@ not installed", WINPOD_ID); return; }
    id away = [objc_getClass("SBAwayController") sharedAwayController];
    BOOL locked = away && [away isLocked];
    // Without a passcode this dismisses the lock screen; with one, iOS asks for it.
    if (locked) [away unlockWithSound:NO];
    [[objc_getClass("SBUIController") sharedInstance] activateApplicationAnimated:app];
    NSLog(@"WinPodKiosk: opened WinPod (was locked: %d)", locked);
}
@end

static IMP origDidFinishLaunching, origExitedCommon;

static void hookDidFinishLaunching(id self, SEL _cmd, id app) {
    ((void (*)(id, SEL, id))origDidFinishLaunching)(self, _cmd, app);
    [WPKiosk openWinPodLater];
}

static void hookExitedCommon(id self, SEL _cmd) {
    ((void (*)(id, SEL))origExitedCommon)(self, _cmd);
    if ([[self displayIdentifier] isEqualToString:WINPOD_ID]) {
        NSLog(@"WinPodKiosk: WinPod exited");
        [WPKiosk openWinPodLater];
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
    NSLog(@"WinPodKiosk: loaded, kiosk %s", kioskOff() ? "off" : "on");
    [pool release];
}
