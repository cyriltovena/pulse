#import "Dashboard.h"

@interface Pulse : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property(nonatomic, readonly) NSStatusItem *item;
@property(nonatomic, readonly) NSPanel *panel;
@property(nonatomic, readonly) PUDashboard *dashboard;
- (void)toggle:(id)sender;
@end
