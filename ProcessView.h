#import "Timeline.h"
#import <AppKit/AppKit.h>

@interface PUProcessView : NSView
@property(nonatomic) PUProcess *targetProcess;
@property(nonatomic, copy) void (^close)(void);
@property(nonatomic, copy) void (^requestStop)(PUProcess *);
- (instancetype)initWithTimeline:(PUTimeline *)timeline;
- (void)refresh;
@end
