#import <UIKit/UIKit.h>
#import "WPSkinView.h"
@class WPPlayer;

// Main screen: the classic skin's main and equalizer windows on top, the track list below.
// Without a skin in Media/WinPod/Skin it shows a note and the track list only.
@interface WPViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UIActionSheetDelegate, WPSkinViewDelegate>
- (void)playIntroIfPresent;
@end
