#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
@interface AppDelegate : NSObject <UIApplicationDelegate> { UIWindow *window; }
@end
@implementation AppDelegate
- (void)applicationDidFinishLaunching:(UIApplication *)app {
  window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 200, 280, 40)];
  l.text = @"WinPod"; [window addSubview:l]; [window makeKeyAndVisible];
  AudioQueueRef q; (void)q;
}
@end
int main(int argc, char *argv[]) {
  NSAutoreleasePool *p = [[NSAutoreleasePool alloc] init];
  int r = UIApplicationMain(argc, argv, nil, @"AppDelegate");
  [p release]; return r;
}
