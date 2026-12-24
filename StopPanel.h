#import "Style.h"

@interface PUStopPanel : NSView
@property(nonatomic, copy) void (^onDismiss)(void);
- (void)present:(PUProcess *)process;
- (void)dismiss;
@end
