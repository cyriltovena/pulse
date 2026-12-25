#import "Timeline.h"
#import <AppKit/AppKit.h>

@interface PUProcessView : NSView
@property(nonatomic) PUProcess *targetProcess;
- (instancetype)initWithTimeline:(PUTimeline *)timeline;
- (void)refresh;
@end
