#import <UIKit/UIKit.h>
#import "WPViewController.h"

@interface WPAppDelegate : NSObject <UIApplicationDelegate> {
    UIWindow *window;
    WPViewController *controller;
}
@end

@implementation WPAppDelegate
- (void)applicationDidFinishLaunching:(UIApplication *)app {
    window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    controller = [[WPViewController alloc] init];
    // iOS 4 has rootViewController (4.0+); the status bar stays visible.
    window.rootViewController = controller;
    [window makeKeyAndVisible];
    [controller playIntroIfPresent];
}

- (void)dealloc {
    [controller release];
    [window release];
    [super dealloc];
}
@end

int main(int argc, char *argv[]) {
    // NSAutoreleasePool, not @autoreleasepool: the iOS 4 libobjc lacks objc_autoreleasePoolPush.
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    int r = UIApplicationMain(argc, argv, nil, @"WPAppDelegate");
    [pool release];
    return r;
}
