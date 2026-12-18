#import <UIKit/UIKit.h>
@class WPPlayer;

// Plain UIKit test screen: track list, transport, 10-band EQ + preamp, CPU readout.
// The Winamp-skinned interface replaces it later; the engine stays the same.
@interface WPViewController : UIViewController <UITableViewDataSource, UITableViewDelegate>
- (void)playIntroIfPresent;
@end
