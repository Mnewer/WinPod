#import <UIKit/UIKit.h>
#include "skin.h"

@class WPSkinView;

@protocol WPSkinViewDelegate
// A button was released inside its area.
- (void)skinView:(WPSkinView *)v tapped:(int)element;
// A slider moves; done is YES when the finger lifts.
- (void)skinView:(WPSkinView *)v slider:(int)element value:(float)value done:(BOOL)done;
@end

// One classic skin window (main or equalizer). It draws at skin size, 275 x 116, and is
// scaled up with nearest-neighbour filtering so the pixels stay sharp.
@interface WPSkinView : UIView {
@public
    skin_main_state main;   // read when isEQ is NO
    skin_eq_state eq;       // read when isEQ is YES
}
- (id)initWithSkin:(const skin_t *)skin eq:(BOOL)isEQ scale:(CGFloat)scale;
@property (nonatomic, assign) id<WPSkinViewDelegate> delegate;
@property (nonatomic, readonly) BOOL isEQ;
// Redraw from main / eq if they changed since the last frame.
- (void)update;
// Debug: when set, each view writes its frame as main.png / eq.png there, at most
// every 2 s. nil turns it off.
+ (void)setSnapshotDir:(NSString *)dir;
// Share of wall time spent drawing in all skin views since the last call, 0..1.
+ (double)takeDrawLoad;
@end
